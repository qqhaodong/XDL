import Foundation
import CryptoKit

/// GraphQL response snapshot recorder & replayer (D8).
/// Files: Library/Application Support/Snapshots/<ownerUserId>/<keyHash>.json
/// Index: snapshot_index table (13 columns in shared DDL).
public final class SnapshotStore {
    public static let shared = SnapshotStore()

    private let db: SQLiteDatabase
    private let queue = DispatchQueue(label: "xdl.snapshot.store", qos: .utility)

    private struct InflightChunks {
        var chunks: [Int: String]
        var totalChunks: Int
        var contextKey: String
        var operationName: String
        var bizParams: String
        var cursor: String
        var createdAt: Date
    }

    private struct ReadHandle {
        let parts: [String]
        let byteSize: Int
        let fetchedAt: Int64
        let nextCursor: String?
        var readIndices: Set<Int>
        let createdAt: Date
    }

    private var inflight: [String: InflightChunks] = [:]
    private var handles: [String: ReadHandle] = [:]
    private let maxBytesQuota: Int64 = Int64(AppConstants.snapshotDefaultMaxBytes)

    private init() {
        self.db = DownloadDB.shared.db
    }

    // MARK: - Pure helpers (unit-testable)

    public static func keyHash(contextKey: String, operationName: String, bizParams: String, cursor: String) -> String {
        let raw = "\(AppConstants.snapshotSchemaVersion)|\(contextKey)|\(operationName)|\(bizParams)|\(cursor)"
        let digest = SHA256.hash(data: Data(raw.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    public static func extractNextCursor(fromBody body: String) -> String? {
        guard let data = body.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data, options: []) else { return nil }
        var queue: [Any] = [root]
        var fallback: String?
        var head = 0
        while head < queue.count && head < 20000 {
            let item = queue[head]
            head += 1
            if let dict = item as? [String: Any] {
                // Direct bottom cursor field first
                for key in dict.keys where key.contains("bottom") && key.lowercased().contains("cursor") {
                    if let s = dict[key] as? String, s.contains("cursor-bottom-") { return s }
                }
                for value in dict.values {
                    if let s = value as? String, s.contains("cursor-bottom-") {
                        if fallback == nil { fallback = s }
                    } else if value is [String: Any] || value is [Any] {
                        queue.append(value)
                    }
                }
            } else if let arr = item as? [Any] {
                for value in arr where value is [String: Any] || value is [Any] {
                    queue.append(value)
                }
            }
        }
        return fallback
    }

    /// Split string into chunks without cutting inside UTF-16 surrogate pairs.
    public static func safeStringChunks(_ text: String, maxUnits: Int) -> [String] {
        let effective = max(1, maxUnits)
        var parts: [String] = []
        var current = String()
        var currentUnits = 0
        for ch in text {
            let u = ch.utf16.count
            if currentUnits > 0 && currentUnits + u > effective {
                parts.append(current)
                current = String()
                currentUnits = 0
            }
            current.append(ch)
            currentUnits += u
        }
        if !current.isEmpty { parts.append(current) }
        return parts
    }

    // MARK: - Storage paths

    private func snapshotsRoot() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let dir = base.appendingPathComponent("Snapshots", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var mutableDir = dir
        var rv = URLResourceValues()
        rv.isExcludedFromBackup = true
        try? mutableDir.setResourceValues(rv)
        return dir
    }

    private func ownerDir(ownerUserId: String) -> URL {
        let safe = ownerUserId.isEmpty ? "unknown" : String(ownerUserId.filter { $0.isNumber || $0.isLetter })
        let dir = snapshotsRoot().appendingPathComponent(safe, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        #if os(iOS)
        try? FileManager.default.setAttributes(
            [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
            ofItemAtPath: dir.path
        )
        #endif
        return dir
    }

    // MARK: - Record (chunked, async file persist)

    public func recordChunk(meta: [String: Any], transferId: String, seq: Int, totalChunks: Int, bodyChunk: String) {
        guard bodyChunk.count <= AppConstants.recordChunkSchemaMaxChars else {
            DiagnosticsKit.shared.log("snapshot", "丢弃超大分片: \(bodyChunk.count)")
            return
        }
        guard totalChunks >= 1, totalChunks <= AppConstants.maxChunksPerTransfer, seq >= 0, seq < totalChunks else { return }

        var completedPayload: (contextKey: String, op: String, biz: String, cursor: String, body: String)? = nil

        queue.sync {
            let now = Date()
            inflight = inflight.filter { now.timeIntervalSince($0.value.createdAt) < TimeInterval(AppConstants.transferHandleTtlSec) }
            if inflight.count >= AppConstants.maxActiveTransferHandles && inflight[transferId] == nil {
                if let oldestKey = inflight.min(by: { $0.value.createdAt < $1.value.createdAt })?.key {
                    inflight.removeValue(forKey: oldestKey)
                }
            }

            let contextKey = meta["contextKey"] as? String ?? "home:foryou"
            let op = meta["operationName"] as? String ?? ""
            let biz = meta["bizParamsCanonical"] as? String ?? "{}"
            let cursor = meta["cursor"] as? String ?? ""

            var entry = inflight[transferId] ?? InflightChunks(
                chunks: [:], totalChunks: totalChunks, contextKey: contextKey, operationName: op, bizParams: biz, cursor: cursor, createdAt: now
            )
            entry.chunks[seq] = bodyChunk
            if entry.chunks.count == totalChunks {
                var pieces: [String] = []
                var complete = true
                for i in 0..<totalChunks {
                    if let p = entry.chunks[i] { pieces.append(p) } else { complete = false; break }
                }
                inflight.removeValue(forKey: transferId)
                if complete {
                    let body = pieces.joined()
                    if body.utf8.count <= AppConstants.maxRecordBodyBytes {
                        completedPayload = (contextKey, op, biz, cursor, body)
                    }
                }
            } else {
                inflight[transferId] = entry
            }
        }

        if let payload = completedPayload {
            queue.async {
                self.persistSnapshot(contextKey: payload.contextKey, operationName: payload.op, biz: payload.biz, cursor: payload.cursor, body: payload.body)
            }
        }
    }

    private func persistSnapshot(contextKey: String, operationName: String, biz: String, cursor: String, body: String) {
        // owner_user_id always taken from native session, NEVER from JS self-report.
        let ownerUserId = currentOwnerUserId()
        guard !ownerUserId.isEmpty else { return }

        let kh = Self.keyHash(contextKey: contextKey, operationName: operationName, bizParams: biz, cursor: cursor)
        let fileName = "\(kh).json"
        let dir = ownerDir(ownerUserId: ownerUserId)
        let fileURL = dir.appendingPathComponent(fileName)
        guard let data = body.data(using: .utf8) else { return }

        do {
            try data.write(to: fileURL, options: .atomic)
        } catch {
            DiagnosticsKit.shared.log("snapshot", "快照写文件失败: \(error.localizedDescription)")
            return
        }

        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        let nextCursor = Self.extractNextCursor(fromBody: body)
        do {
            try db.run("""
                INSERT OR REPLACE INTO snapshot_index
                (key_hash, owner_user_id, context_key, operation_name, biz_params_canonical, cursor, next_cursor,
                 file_name, byte_size, fetched_at, last_accessed_at, schema_version, protected_until)
                VALUES (?,?,?,?,?,?,?,?,?,?,?,?,COALESCE((SELECT protected_until FROM snapshot_index WHERE key_hash=?), 0))
                """, bindings: [
                    kh, ownerUserId, contextKey, operationName, biz, cursor, nextCursor,
                    fileName, data.count, nowMs, nowMs, AppConstants.snapshotSchemaVersion, kh
                ])
        } catch {
            DiagnosticsKit.shared.log("snapshot", "快照索引写入失败: \(error.localizedDescription)")
            return
        }
        enforceLRUQuota(ownerUserId: ownerUserId)
    }

    public static func effectiveOwnerUserId() -> String {
        // Never return empty string so recorded snapshots are never silently dropped; stable fallback preserves isolation.
        let u = UserDefaults.standard.string(forKey: "xdl_session_user_id") ?? ""
        return u.isEmpty ? "local_account" : u
    }

    private func currentOwnerUserId() -> String {
        return Self.effectiveOwnerUserId()
    }

    private func enforceLRUQuota(ownerUserId: String) {
        typealias LruRow = (keyHash: String, fileName: String, size: Int64)
        let rows: [LruRow] = (try? db.query(
            "SELECT key_hash, file_name, byte_size FROM snapshot_index WHERE owner_user_id=? AND protected_until < ? ORDER BY last_accessed_at ASC",
            bindings: [ownerUserId, Int64(Date().timeIntervalSince1970 * 1000)],
            map: { s -> LruRow in
                return (SQLiteDatabase.text(s, 0), SQLiteDatabase.text(s, 1), SQLiteDatabase.int64(s, 2))
            }
        )) ?? []
        var total = rows.reduce(Int64(0)) { $0 + $1.2 }
        let dir = ownerDir(ownerUserId: ownerUserId)
        for r in rows {
            guard total > maxBytesQuota else { break }
            try? FileManager.default.removeItem(at: dir.appendingPathComponent(r.1))
            try? db.run("DELETE FROM snapshot_index WHERE key_hash=?", bindings: [r.0])
            total -= r.2
        }
    }

    // MARK: - Lookup (inline or chunk handle)

    public func lookup(contextKey: String, operationName: String, bizParamsCanonical: String, cursor: String) -> [String: Any] {
        let ownerUserId = currentOwnerUserId()
        guard !ownerUserId.isEmpty else { return ["hit": false] }

        let kh = Self.keyHash(contextKey: contextKey, operationName: operationName, bizParams: bizParamsCanonical, cursor: cursor)
        typealias LookupRow = (fileName: String, byteSize: Int64, fetchedAt: Int64, nextCursor: String?, ownerUserId: String, schemaVersion: Int64)
        let lookupRows: [LookupRow] = (try? db.query(
            "SELECT file_name, byte_size, fetched_at, next_cursor, owner_user_id, schema_version FROM snapshot_index WHERE key_hash=?",
            bindings: [kh],
            map: { s -> LookupRow in
                return (
                    SQLiteDatabase.text(s, 0),
                    SQLiteDatabase.int64(s, 1),
                    SQLiteDatabase.int64(s, 2),
                    SQLiteDatabase.optText(s, 3),
                    SQLiteDatabase.text(s, 4),
                    SQLiteDatabase.int64(s, 5)
                )
            }
        )) ?? []
        guard let row = lookupRows.first else {
            return ["hit": false]
        }

        // Never serve another account's timeline snapshot
        guard row.4 == ownerUserId, Int(row.5) == AppConstants.snapshotSchemaVersion else {
            return ["hit": false]
        }

        let fileURL = ownerDir(ownerUserId: ownerUserId).appendingPathComponent(row.0)
        guard let data = try? Data(contentsOf: fileURL) else { return ["hit": false] }
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        try? db.run("UPDATE snapshot_index SET last_accessed_at=? WHERE key_hash=?", bindings: [nowMs, kh])

        let bodyStr = String(decoding: data, as: UTF8.self)
        if bodyStr.utf8.count <= AppConstants.bridgeInlineMaxBytes {
            return [
                "hit": true,
                "body": bodyStr,
                "fetchedAt": row.2,
                "nextCursor": row.3 ?? NSNull(),
                "byteSize": row.1
            ]
        }

        let parts = Self.safeStringChunks(bodyStr, maxUnits: AppConstants.readChunkChars)
        let handleId = "rd_" + UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()

        queue.sync {
            let now = Date()
            handles = handles.filter { now.timeIntervalSince($0.value.createdAt) < TimeInterval(AppConstants.transferHandleTtlSec) }
            while handles.count >= AppConstants.maxActiveTransferHandles {
                guard let oldest = handles.min(by: { $0.value.createdAt < $1.value.createdAt })?.key else { break }
                handles.removeValue(forKey: oldest)
            }
            handles[handleId] = ReadHandle(parts: parts, byteSize: data.count, fetchedAt: row.2, nextCursor: row.3, readIndices: [], createdAt: now)
        }

        return [
            "hit": true,
            "transferId": handleId,
            "chunkCount": parts.count,
            "totalBytes": row.1,
            "fetchedAt": row.2,
            "nextCursor": row.3 ?? NSNull()
        ]
    }

    public func readChunk(transferId: String, seq: Int) -> [String: Any]? {
        return queue.sync {
            let now = Date()
            handles = handles.filter { now.timeIntervalSince($0.value.createdAt) < TimeInterval(AppConstants.transferHandleTtlSec) }
            guard var h = handles[transferId], seq >= 0, seq < h.parts.count else { return nil }
            let chunk = h.parts[seq]
            h.readIndices.insert(seq)
            if h.readIndices.count == h.parts.count {
                handles.removeValue(forKey: transferId)
            } else {
                handles[transferId] = h
            }
            return ["bodyChunk": chunk, "seq": seq]
        }
    }

    public func pageReplayed(contextKey: String, operationName: String, cursor: String) {
        queue.async {
            let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
            let protectUntil = nowMs + Int64(AppConstants.protectedChainTtlSec) * 1000
            try? self.db.run("""
                UPDATE snapshot_index SET last_accessed_at=?, protected_until=?
                WHERE owner_user_id=? AND context_key=? AND operation_name=? AND (cursor=? OR next_cursor=?)
                """, bindings: [nowMs, protectUntil, self.currentOwnerUserId(), contextKey, operationName, cursor, cursor])
        }
    }

    public func clearProtectedLocks() {
        try? db.run("UPDATE snapshot_index SET protected_until=0")
    }

    public func clearAllSnapshots() {
        let root = snapshotsRoot()
        try? FileManager.default.removeItem(at: root)
        try? db.run("DELETE FROM snapshot_index")
        queue.sync {
            inflight.removeAll()
            handles.removeAll()
        }
    }

    public func storageBytes() -> Int64 {
        let root = snapshotsRoot()
        guard let urls = try? FileManager.default.subpathsOfDirectory(atPath: root.path) else { return 0 }
        var total: Int64 = 0
        for rel in urls {
            let full = root.appendingPathComponent(rel).path
            if let attrs = try? FileManager.default.attributesOfItem(atPath: full),
               let sz = attrs[.size] as? NSNumber {
                total += sz.int64Value
            }
        }
        return total
    }
}
