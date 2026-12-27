import Foundation
import SQLite3

public enum DBError: Error, LocalizedError {
    case openFailed(String)
    case execFailed(String)
    case prepareFailed(String)
    case stepFailed(String)

    public var errorDescription: String? {
        switch self {
        case .openFailed(let m), .execFailed(let m), .prepareFailed(let m), .stepFailed(let m): return m
        }
    }
}

private let SQLITE_TRANSIENT_DTOR = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

/// Thread-safe serial SQLite3 wrapper backed by a private serial DispatchQueue.
public final class SQLiteDatabase {
    private var handle: OpaquePointer?
    private let queue = DispatchQueue(label: "xdl.db.serial", qos: .userInitiated)
    private let queueSpecificKey = DispatchSpecificKey<UInt8>()
    public let dbFileURL: URL

    public init(dbFileURL: URL) throws {
        self.dbFileURL = dbFileURL
        let dir = dbFileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var h: OpaquePointer?
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
        if sqlite3_open_v2(dbFileURL.path, &h, flags, nil) != SQLITE_OK {
            let msg = h.flatMap { String(cString: sqlite3_errmsg($0)) } ?? "sqlite open failed"
            if let h { sqlite3_close(h) }
            throw DBError.openFailed(msg)
        }
        self.handle = h
        queue.setSpecific(key: queueSpecificKey, value: 1)
        _ = sqlite3_busy_timeout(h, 3000)

        // Apply shared DDL baseline (single source of truth from shared/specs/db-schema-v1.sql).
        var ddl: String?
        if let url = Bundle.main.url(forResource: "db-schema-v1", withExtension: "sql") {
            ddl = try? String(contentsOf: url, encoding: .utf8)
        }
        if let sqlText = ddl {
            _ = try? execScript(sqlText)
        }
        _ = try? execScript("PRAGMA journal_mode=WAL;")

        // File protection (PRD §11.2: NSFileProtectionCompleteUntilFirstUserAuthentication)
        #if os(iOS)
        try? FileManager.default.setAttributes(
            [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
            ofItemAtPath: dbFileURL.path
        )
        #endif
    }

    deinit {
        queue.sync {
            if let h = handle {
                sqlite3_close(h)
                handle = nil
            }
        }
    }

    /// Reentrancy-safe serial execution: runs inline when already on our serial queue (needed by transaction{}).
    private func syncOnQueue<T>(_ body: () throws -> T) rethrows -> T {
        if DispatchQueue.getSpecific(key: queueSpecificKey) != nil {
            return try body()
        }
        return try queue.sync {
            return try body()
        }
    }

    private func bind(_ stmt: OpaquePointer, bindings: [Any?]) {
        for (i, b) in bindings.enumerated() {
            let idx = Int32(i + 1)
            guard let val = b, !(val is NSNull) else {
                sqlite3_bind_null(stmt, idx)
                continue
            }
            switch val {
            case let s as String:
                sqlite3_bind_text(stmt, idx, s, -1, SQLITE_TRANSIENT_DTOR)
            case let i as Int:
                sqlite3_bind_int64(stmt, idx, Int64(i))
            case let i64 as Int64:
                sqlite3_bind_int64(stmt, idx, i64)
            case let n as NSNumber:
                if CFGetTypeID(n) == CFBooleanGetTypeID() {
                    sqlite3_bind_int64(stmt, idx, n.boolValue ? 1 : 0)
                } else {
                    sqlite3_bind_double(stmt, idx, n.doubleValue)
                }
            case let d as Double:
                sqlite3_bind_double(stmt, idx, d)
            case let data as Data:
                data.withUnsafeBytes { raw in
                    if let base = raw.baseAddress {
                        sqlite3_bind_blob(stmt, idx, base, Int32(data.count), SQLITE_TRANSIENT_DTOR)
                    } else {
                        sqlite3_bind_null(stmt, idx)
                    }
                }
            default:
                sqlite3_bind_text(stmt, idx, String(describing: val), -1, SQLITE_TRANSIENT_DTOR)
            }
        }
    }

    @discardableResult
    public func run(_ sql: String, bindings: [Any?] = []) throws -> Int {
        return try syncOnQueue {
            guard let h = handle else { throw DBError.execFailed("db closed") }
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(h, sql, -1, &stmt, nil) == SQLITE_OK else {
                throw DBError.prepareFailed(String(cString: sqlite3_errmsg(h)))
            }
            defer { sqlite3_finalize(stmt) }
            bind(stmt!, bindings: bindings)
            var rc = sqlite3_step(stmt)
            while rc == SQLITE_ROW { rc = sqlite3_step(stmt) }
            guard rc == SQLITE_DONE else {
                throw DBError.stepFailed(String(cString: sqlite3_errmsg(h)))
            }
            return Int(sqlite3_changes(h))
        }
    }

    public func query<T>(_ sql: String, bindings: [Any?] = [], map: (OpaquePointer) -> T) throws -> [T] {
        return try syncOnQueue {
            guard let h = handle else { throw DBError.execFailed("db closed") }
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(h, sql, -1, &stmt, nil) == SQLITE_OK else {
                throw DBError.prepareFailed(String(cString: sqlite3_errmsg(h)))
            }
            defer { sqlite3_finalize(stmt) }
            bind(stmt!, bindings: bindings)
            var results: [T] = []
            var rc = sqlite3_step(stmt)
            while rc == SQLITE_ROW {
                results.append(map(stmt!))
                rc = sqlite3_step(stmt)
            }
            guard rc == SQLITE_DONE else {
                throw DBError.stepFailed(String(cString: sqlite3_errmsg(h)))
            }
            return results
        }
    }

    public func execScript(_ script: String) throws {
        return try syncOnQueue {
            guard let h = handle else { throw DBError.execFailed("db closed") }
            var errMsg: UnsafeMutablePointer<Int8>?
            if sqlite3_exec(h, script, nil, nil, &errMsg) != SQLITE_OK {
                let msg = errMsg.map { String(cString: $0) } ?? "sqlite exec failed"
                if let errMsg { sqlite3_free(errMsg) }
                throw DBError.execFailed(msg)
            }
        }
    }

    public func transaction<T>(_ body: () throws -> T) throws -> T {
        return try syncOnQueue {
            try execScript("BEGIN IMMEDIATE TRANSACTION;")
            do {
                let out = try body()
                try execScript("COMMIT;")
                return out
            } catch {
                try? execScript("ROLLBACK;")
                throw error
            }
        }
    }

    public static func text(_ stmt: OpaquePointer, _ idx: Int32) -> String {
        guard let c = sqlite3_column_text(stmt, idx) else { return "" }
        return String(cString: c)
    }

    public static func optText(_ stmt: OpaquePointer, _ idx: Int32) -> String? {
        if sqlite3_column_type(stmt, idx) == SQLITE_NULL { return nil }
        return text(stmt, idx)
    }

    public static func int64(_ stmt: OpaquePointer, _ idx: Int32) -> Int64 {
        return sqlite3_column_int64(stmt, idx)
    }

    public static func optInt(_ stmt: OpaquePointer, _ idx: Int32) -> Int? {
        if sqlite3_column_type(stmt, idx) == SQLITE_NULL { return nil }
        return Int(sqlite3_column_int64(stmt, idx))
    }

    public static func double(_ stmt: OpaquePointer, _ idx: Int32) -> Double {
        return sqlite3_column_double(stmt, idx)
    }

    public static func optDouble(_ stmt: OpaquePointer, _ idx: Int32) -> Double? {
        if sqlite3_column_type(stmt, idx) == SQLITE_NULL { return nil }
        return sqlite3_column_double(stmt, idx)
    }

    public static func bool(_ stmt: OpaquePointer, _ idx: Int32) -> Bool {
        return sqlite3_column_int64(stmt, idx) != 0
    }
}
