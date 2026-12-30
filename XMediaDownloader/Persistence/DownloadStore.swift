import Foundation
import SQLite3

public struct BatchEnqueueResult {
    public var addedTasks: [DownloadTask]
    public var skippedCount: Int
    public var autoDownloadApplied: Bool
}

public struct BatchSummary {
    public var totalSelected: Int
    public var actionableCount: Int
    public var skippedCount: Int
}

/// DownloadTask persistence & state transitions (34 columns, transaction dedupe on activeStatuses).
public final class DownloadDB {
    public static let shared: DownloadDB = {
        do {
            let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            let url = base.appendingPathComponent("XDLDatabase.sqlite", isDirectory: false)
            return try DownloadDB(url: url)
        } catch {
            fatalError("Failed to open XDLDatabase.sqlite: \(error)")
        }
    }()

    public let db: SQLiteDatabase

    public init(url: URL) throws {
        self.db = try SQLiteDatabase(dbFileURL: url)
    }

    public static let activeSQLList = "'queued','downloading','paused','waitingWifi','preparing','saving','pendingAuth'"

    private static func partialDir() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let dir = base.appendingPathComponent("Downloads/.partial", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var mutableDir = dir
        try? mutableDir.setResourceValues(values)
        return dir
    }

    public static func partialFileURL(taskId: String) -> URL {
        return partialDir().appendingPathComponent("\(taskId)\(AppConstants.partialFileSuffix)", isDirectory: false)
    }

    private static let selectCols = """
    id, dedupe_key, tweet_id, tweet_url, kind, video_index, image_media_key, media_order,
    file_name, quality, quality_label, format, width, height, remote_url, source_kind, origin_tab,
    thumb_local_path, thumb_remote_url, total_bytes, downloaded_bytes, status, pause_reason,
    pending_save, error_code, error_message, created_at, completed_at, dest_type, dest_ref,
    file_size_saved, last_play_position_ms, batch_id, origin_user_id
    """

    private func rowToTask(_ s: OpaquePointer) -> DownloadTask {
        var i: Int32 = 0
        func nextText() -> String { defer { i += 1 }; return SQLiteDatabase.text(s, i) }
        func nextOptText() -> String? { defer { i += 1 }; return SQLiteDatabase.optText(s, i) }
        func nextInt64() -> Int64 { defer { i += 1 }; return SQLiteDatabase.int64(s, i) }
        func nextOptInt() -> Int? { defer { i += 1 }; return SQLiteDatabase.optInt(s, i) }
        func nextOptInt64() -> Int64? {
            defer { i += 1 }
            if sqlite3_column_type(s, i) == SQLITE_NULL { return nil }
            return SQLiteDatabase.int64(s, i)
        }

        // Explicit index mapping from column 0:
        i = 0
        let c0 = nextText()
        let c1 = nextText()
        let c2 = nextText()
        let c3 = nextText()
        let c4 = nextText()
        let c5 = nextOptInt()
        let c6 = nextOptText()
        let c7 = Int(nextInt64())
        let c8 = nextText()
        let c9 = nextText()
        let c10 = nextText()
        let c11 = nextText()
        let c12 = nextOptInt()
        let c13 = nextOptInt()
        let c14 = nextText()
        let c15 = nextText()
        let c16 = nextText()
        let c17 = nextOptText()
        let c18 = nextOptText()
        let c19 = nextInt64()
        let c20 = nextInt64()
        let c21 = nextText()
        let c22 = nextOptText()
        let c23 = SQLiteDatabase.bool(s, 23); i = 24
        let c24 = nextOptText()
        let c25 = nextOptText()
        let c26 = nextInt64()
        let c27 = nextOptInt64()
        let c28 = nextOptText()
        let c29 = nextOptText()
        let c30 = nextOptInt64()
        let c31 = nextInt64()
        let c32 = nextText()
        let c33 = nextText()

        return DownloadTask(
            id: c0, dedupeKey: c1, tweetId: c2, tweetUrl: c3,
            kind: MediaKind(rawValue: c4) ?? .video,
            videoIndex: c5, imageMediaKey: c6, mediaOrder: c7,
            fileName: c8, quality: c9, qualityLabel: c10, format: c11,
            width: c12, height: c13, remoteUrl: c14,
            sourceKind: SourceKind(rawValue: c15) ?? .selfMedia,
            originTab: c16, thumbLocalPath: c17, thumbRemoteUrl: c18,
            totalBytes: c19, downloadedBytes: c20,
            status: TaskStatus(rawValue: c21) ?? .paused,
            pauseReason: c22.flatMap { PauseReason(rawValue: $0) },
            pendingSave: c23, errorCode: c24, errorMessage: c25,
            createdAt: c26, completedAt: c27, destType: c28, destRef: c29,
            fileSizeSaved: c30, lastPlayPositionMs: c31, batchId: c32, originUserId: c33
        )
    }

    public func fetchAll() -> [DownloadTask] {
        let rows = (try? db.query("SELECT \(Self.selectCols) FROM download_tasks", map: rowToTask)) ?? []
        let active = rows.filter { !$0.isCompleted }.sorted { $0.createdAt > $1.createdAt }
        let done = rows.filter { $0.isCompleted }.sorted { ($0.completedAt ?? 0) > ($1.completedAt ?? 0) }
        return active + done
    }

    public func fetch(id: String) -> DownloadTask? {
        return (try? db.query("SELECT \(Self.selectCols) FROM download_tasks WHERE id = ?", bindings: [id], map: rowToTask))?.first
    }

    public func activeDedupeKeys() -> Set<String> {
        let rows: [String] = (try? db.query(
            "SELECT dedupe_key FROM download_tasks WHERE status IN (\(Self.activeSQLList))",
            map: { s in SQLiteDatabase.text(s, 0) }
        )) ?? []
        return Set(rows)
    }

    public func downloadedDedupeKeys() -> Set<String> {
        let rows: [String] = (try? db.query(
            "SELECT DISTINCT dedupe_key FROM download_tasks WHERE status = 'completed'",
            map: { s in SQLiteDatabase.text(s, 0) }
        )) ?? []
        return Set(rows)
    }

    public func activeCount() -> Int {
        let c: [Int64] = (try? db.query("SELECT COUNT(*) FROM download_tasks WHERE status IN (\(Self.activeSQLList))", map: { s in SQLiteDatabase.int64(s, 0) })) ?? [0]
        return Int(c.first ?? 0)
    }

    public func nonCompletedTweetIds() -> Set<String> {
        let ids: [String] = (try? db.query("SELECT DISTINCT tweet_id FROM download_tasks WHERE status != 'completed'", map: { s in SQLiteDatabase.text(s, 0) })) ?? []
        return Set(ids)
    }

    /// D6: autoDownload read ONLY here at enqueue time. Switch flips never touch existing rows.
    public func enqueueBatch(
        items: [UnifiedMediaItem],
        createdAt: Date,
        autoDownload: Bool,
        originUserId: String
    ) throws -> BatchEnqueueResult {
        return try db.transaction {
            let existingRows: [String] = try db.query(
                "SELECT dedupe_key FROM download_tasks WHERE status IN (\(Self.activeSQLList))",
                map: { s in SQLiteDatabase.text(s, 0) }
            )
            let existingKeys = Set(existingRows)
            // Also de-dupe within the requested items themselves (same dedupeKey twice in one confirm)
            var seenInBatch = Set<String>()
            var selected: [UnifiedMediaItem] = []
            for it in items {
                guard it.isSelectable else { continue }
                if existingKeys.contains(it.dedupeKey) || seenInBatch.contains(it.dedupeKey) { continue }
                seenInBatch.insert(it.dedupeKey)
                selected.append(it)
            }
            if selected.isEmpty {
                return BatchEnqueueResult(addedTasks: [], skippedCount: items.count, autoDownloadApplied: autoDownload)
            }

            let batchId = UUID().uuidString.lowercased()
            let createdMs = Int64(createdAt.timeIntervalSince1970 * 1000)
            let existingNamesArr: [String] = try db.query(
                "SELECT file_name FROM download_tasks WHERE status != 'completed'",
                map: { s in SQLiteDatabase.text(s, 0) }
            )
            var existingFileNames = Set(existingNamesArr)

            var out: [DownloadTask] = []
            for (idx, u) in selected.enumerated() {
                let rawName = FileNamer.makeFileName(item: u, batchItems: selected, createdAt: createdAt)
                let finalName = FileNamer.uniquified(rawName) { existingFileNames.contains($0) }
                existingFileNames.insert(finalName)
                let st: TaskStatus = autoDownload ? .queued : .paused
                let pr: String? = autoDownload ? nil : PauseReason.autoStartOff.rawValue
                let id = UUID().uuidString.lowercased()
                try db.run("""
                    INSERT INTO download_tasks (\(Self.selectCols)) VALUES
                    (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)
                    """, bindings: [
                    id, u.dedupeKey, u.tweetId, u.tweetUrl, u.kind.rawValue, u.videoIndex, u.imageMediaKey,
                    u.mediaOrder, finalName, u.quality, u.qualityLabel, u.format, u.width == 0 ? nil : u.width, u.height == 0 ? nil : u.height,
                    u.remoteUrl, u.sourceKind.rawValue, u.originTab, nil, u.thumbRemoteUrl,
                    -1, 0, st.rawValue, pr, 0, nil, nil, createdMs, nil, nil, nil, nil, 0, batchId, originUserId
                ])
                out.append(DownloadTask(
                    id: id, dedupeKey: u.dedupeKey, tweetId: u.tweetId, tweetUrl: u.tweetUrl,
                    kind: u.kind, videoIndex: u.videoIndex, imageMediaKey: u.imageMediaKey, mediaOrder: u.mediaOrder,
                    fileName: finalName, quality: u.quality, qualityLabel: u.qualityLabel, format: u.format,
                    width: u.width, height: u.height, remoteUrl: u.remoteUrl, sourceKind: u.sourceKind,
                    originTab: u.originTab, thumbLocalPath: nil, thumbRemoteUrl: u.thumbRemoteUrl,
                    totalBytes: -1, downloadedBytes: 0, status: st,
                    pauseReason: pr.flatMap { PauseReason(rawValue: $0) },
                    pendingSave: false, errorCode: nil, errorMessage: nil,
                    createdAt: createdMs, completedAt: nil, destType: nil, destRef: nil,
                    fileSizeSaved: nil, lastPlayPositionMs: 0, batchId: batchId, originUserId: originUserId
                ))
                _ = idx
            }
            return BatchEnqueueResult(addedTasks: out, skippedCount: items.count - out.count, autoDownloadApplied: autoDownload)
        }
    }

    public func updateStatus(
        id: String,
        status: TaskStatus,
        pauseReason: PauseReason? = nil,
        errorCode: String? = nil,
        errorMessage: String? = nil,
        pendingSave: Bool? = nil
    ) {
        try? db.run("""
            UPDATE download_tasks SET status=?, pause_reason=?, error_code=?, error_message=?, pending_save=COALESCE(?, pending_save) WHERE id=?
            """, bindings: [status.rawValue, pauseReason?.rawValue, errorCode, errorMessage, pendingSave == nil ? nil : (pendingSave! ? 1 : 0), id])
    }

    public func updateProgress(id: String, downloadedBytes: Int64, totalBytes: Int64) {
        try? db.run("UPDATE download_tasks SET downloaded_bytes=?, total_bytes=? WHERE id=?", bindings: [downloadedBytes, totalBytes, id])
    }

    public func updateRemoteURL(id: String, remoteUrl: String) {
        try? db.run("UPDATE download_tasks SET remote_url=? WHERE id=?", bindings: [remoteUrl, id])
    }

    public func markCompleted(id: String, completedAt: Date, destType: String, destRef: String, fileSizeSaved: Int64, finalFileName: String? = nil) throws {
        let ms = Int64(completedAt.timeIntervalSince1970 * 1000)
        let changedRows: Int
        if let fn = finalFileName {
            changedRows = try db.run("""
                UPDATE download_tasks SET status='completed', pause_reason=NULL, error_code=NULL, error_message=NULL,
                pending_save=0, completed_at=?, dest_type=?, dest_ref=?, file_size_saved=?, file_name=?, downloaded_bytes=? WHERE id=?
                """, bindings: [ms, destType, destRef, fileSizeSaved, fn, fileSizeSaved, id])
        } else {
            changedRows = try db.run("""
                UPDATE download_tasks SET status='completed', pause_reason=NULL, error_code=NULL, error_message=NULL,
                pending_save=0, completed_at=?, dest_type=?, dest_ref=?, file_size_saved=?, downloaded_bytes=? WHERE id=?
                """, bindings: [ms, destType, destRef, fileSizeSaved, fileSizeSaved, id])
        }
        guard changedRows == 1 else {
            throw DBError.execFailed("无法更新下载完成状态：任务记录不存在")
        }
    }

    public func updatePlayPosition(id: String, ms: Int64) {
        try? db.run("UPDATE download_tasks SET last_play_position_ms=? WHERE id=?", bindings: [ms, id])
    }

    public func delete(ids: [String]) {
        for id in ids { try? db.run("DELETE FROM download_tasks WHERE id=?", bindings: [id]) }
    }

    public func partialBytes(taskId: String) -> Int64 {
        let u = Self.partialFileURL(taskId: taskId)
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: u.path),
              let sz = attrs[.size] as? NSNumber else { return 0 }
        return sz.int64Value
    }

    /// Reconciliation on process launch (PRD §7.5).
    public func reconcileOnLaunch(autoDownload: Bool, wifiSatisfied: Bool) {
        let all = fetchAll().filter { !$0.isCompleted }
        for t in all {
            let bytes = partialBytes(taskId: t.id)
            if bytes != t.downloadedBytes {
                try? db.run("UPDATE download_tasks SET downloaded_bytes=? WHERE id=?", bindings: [bytes, t.id])
            }
            let totalDone = (t.totalBytes > 0 && bytes == t.totalBytes) || t.pendingSave
            if totalDone {
                updateStatus(id: t.id, status: .pendingAuth, pauseReason: nil, pendingSave: true)
                continue
            }
            switch t.status {
            case .paused where t.pauseReason == .user || t.pauseReason == .autoStartOff:
                // Keep manual pause untouched
                break
            case .queued, .downloading, .preparing, .saving, .waitingWifi, .paused:
                if autoDownload && wifiSatisfied {
                    updateStatus(id: t.id, status: .queued, pauseReason: nil)
                } else {
                    updateStatus(id: t.id, status: .paused, pauseReason: .systemRestart)
                }
            default:
                break
            }
        }
    }

    public static func partialStorageBytes() -> Int64 {
        let dir = partialDir()
        let urls = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        var total: Int64 = 0
        for u in urls {
            if let sz = try? u.resourceValues(forKeys: [.fileSizeKey]).fileSize { total += Int64(sz) }
        }
        return total
    }

    public static func removePartialFile(taskId: String) {
        let u = partialFileURL(taskId: taskId)
        try? FileManager.default.removeItem(at: u)
    }
}
