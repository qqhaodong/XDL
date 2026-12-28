import Foundation
import UIKit
import Photos
import AVFoundation
import UniformTypeIdentifiers

public enum ExportFailure: Error, LocalizedError {
    case permissionDenied
    case partialMissing
    case albumNotFound
    case ioFailed(String)

    public var errorDescription: String? {
        switch self {
        case .permissionDenied: return "需要相册读写权限才能保存到 “x download” 相簿"
        case .partialMissing: return "沙箱临时文件不存在"
        case .albumNotFound: return "未能定位 x download 相簿"
        case .ioFailed(let m): return m
        }
    }
}

/// Stage B exporter for iOS: exports complete .part file into PhotoKit custom album `x download` (lowercase x).
public final class StorageExporter {
    public static let shared = StorageExporter()

    private let albumTitle = AppConstants.iosAlbumName // "x download" exact lowercase!
    private let albumIdKey = "ios_x_download_album_local_id"

    private init() {}

    public var albumLocalId: String? {
        get { UserDefaults.standard.string(forKey: albumIdKey) }
        set { UserDefaults.standard.set(newValue, forKey: albumIdKey) }
    }

    public func authorizationStatus() -> PHAuthorizationStatus {
        PHPhotoLibrary.authorizationStatus(for: .readWrite)
    }

    public func hasFullPermission() -> Bool {
        let s = authorizationStatus()
        return s == .authorized
    }

    public func requestReadWritePermission() async -> PHAuthorizationStatus {
        await withCheckedContinuation { cont in
            PHPhotoLibrary.requestAuthorization(for: .readWrite) { status in
                cont.resume(returning: status)
            }
        }
    }

    public func openSystemSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) {
            UIApplication.shared.open(url, options: [:])
        }
    }

    private func performChanges(_ changes: @escaping () -> Void) async throws {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            PHPhotoLibrary.shared().performChanges(changes) { success, error in
                if success { cont.resume() }
                else { cont.resume(throwing: error ?? ExportFailure.ioFailed("相册操作未完成")) }
            }
        }
    }

    public func resolveAlbumCollection() async throws -> PHAssetCollection {
        if let savedId = albumLocalId {
            let fetched = PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [savedId], options: nil)
            if let col = fetched.firstObject {
                return col
            }
        }

        let fetchOptions = PHFetchOptions()
        fetchOptions.predicate = NSPredicate(format: "title = %@", albumTitle)
        let existing = PHAssetCollection.fetchAssetCollections(with: .album, subtype: .albumRegular, options: fetchOptions)
        if let found = existing.firstObject {
            albumLocalId = found.localIdentifier
            return found
        }

        var placeholderId: String?
        try await performChanges {
            let req = PHAssetCollectionChangeRequest.creationRequestForAssetCollection(withTitle: self.albumTitle)
            placeholderId = req.placeholderForCreatedAssetCollection.localIdentifier
        }
        let fetched = PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [placeholderId ?? ""], options: nil)
        guard let col = fetched.firstObject else { throw ExportFailure.albumNotFound }
        albumLocalId = col.localIdentifier
        return col
    }

    /// Export Stage A complete `.part` into `x download` album. Only marks `completed` AFTER PhotoKit succeeds.
    public func exportTaskToAlbum(_ task: DownloadTask) async throws -> String {
        let partialURL = DownloadDB.partialFileURL(taskId: task.id)
        let fileSize = DownloadDB.shared.partialBytes(taskId: task.id)
        guard fileSize > 0, FileManager.default.fileExists(atPath: partialURL.path) else {
            throw ExportFailure.partialMissing
        }

        guard hasFullPermission() else {
            throw ExportFailure.permissionDenied
        }

        let collection = try await resolveAlbumCollection()

        // Temporarily name a clean copy so PhotoKit originalFilename carries final fileName (without touching .part offset logic)
        let workDir = FileManager.default.temporaryDirectory.appendingPathComponent("XDLExport", isDirectory: true)
        try? FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)
        let workFile = workDir.appendingPathComponent("\(task.id)_\(FileNamer.sanitizeToken(task.fileName))")
        try? FileManager.default.removeItem(at: workFile)
        try FileManager.default.copyItem(at: partialURL, to: workFile)
        defer { try? FileManager.default.removeItem(at: workFile) }

        var assetLocalId: String?
        do {
            try await performChanges {
                let req = PHAssetCreationRequest.forAsset()
                let opts = PHAssetResourceCreationOptions()
                opts.originalFilename = task.fileName
                req.addResource(with: task.kind.isVideoLike ? .video : .photo, fileURL: workFile, options: opts)
                assetLocalId = req.placeholderForCreatedAsset?.localIdentifier
                if let placeholder = req.placeholderForCreatedAsset {
                    let albumReq = PHAssetCollectionChangeRequest(for: collection)
                    albumReq?.addAssets([placeholder] as NSArray)
                }
            }
        } catch {
            // Fallback for WebP or unsupported direct format: transcode image to PNG via UIImage
            if !task.kind.isVideoLike, let image = UIImage(contentsOfFile: workFile.path), let pngData = image.pngData() {
                let pngFile = workDir.appendingPathComponent("\(task.id)_converted.png")
                try pngData.write(to: pngFile, options: .atomic)
                defer { try? FileManager.default.removeItem(at: pngFile) }
                let newName = (task.fileName as NSString).deletingPathExtension + ".png"
                try await performChanges {
                    let req = PHAssetCreationRequest.forAsset()
                    let opts = PHAssetResourceCreationOptions()
                    opts.originalFilename = newName
                    req.addResource(with: .photo, fileURL: pngFile, options: opts)
                    assetLocalId = req.placeholderForCreatedAsset?.localIdentifier
                    if let placeholder = req.placeholderForCreatedAsset {
                        let albumReq = PHAssetCollectionChangeRequest(for: collection)
                        albumReq?.addAssets([placeholder] as NSArray)
                    }
                }
                guard let localId = assetLocalId else { throw ExportFailure.albumNotFound }
                // Commit DB transaction FIRST, then remove .part sandbox copy
                try DownloadDB.shared.markCompleted(id: task.id, completedAt: Date(), destType: "iosPhotos", destRef: localId, fileSizeSaved: Int64(pngData.count), finalFileName: newName)
                DownloadDB.removePartialFile(taskId: task.id)
                cacheLocalThumbFromAlbum(localId: localId, taskId: task.id)
                return localId
            }
            throw ExportFailure.ioFailed("导出到相册失败: \(error.localizedDescription)")
        }

        guard let localId = assetLocalId else { throw ExportFailure.albumNotFound }

        // DB commit -> then remove partial file (red line: DB first!)
        try DownloadDB.shared.markCompleted(id: task.id, completedAt: Date(), destType: "iosPhotos", destRef: localId, fileSizeSaved: fileSize, finalFileName: task.fileName)
        DownloadDB.removePartialFile(taskId: task.id)
        cacheLocalThumbFromAlbum(localId: localId, taskId: task.id)
        DiagnosticsKit.shared.log("export", "已导出至 x download 相簿: \(task.fileName)")
        return localId
    }

    private func cacheLocalThumbFromAlbum(localId: String, taskId: String) {
        DispatchQueue.global(qos: .utility).async {
            let assets = PHAsset.fetchAssets(withLocalIdentifiers: [localId], options: nil)
            guard let asset = assets.firstObject else { return }
            let opts = PHImageRequestOptions()
            opts.isNetworkAccessAllowed = true
            opts.isSynchronous = true
            opts.deliveryMode = .highQualityFormat
            PHImageManager.default().requestImage(for: asset, targetSize: CGSize(width: 240, height: 240), contentMode: .aspectFill, options: opts) { img, _ in
                if let img, let data = img.jpegData(compressionQuality: 0.8) {
                    let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first!
                        .appendingPathComponent("Thumbs", isDirectory: true)
                    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                    let file = dir.appendingPathComponent("\(taskId).jpg")
                    try? data.write(to: file)
                    if let s = try? SQLiteDatabase(dbFileURL: DownloadDB.shared.db.dbFileURL) {
                        _ = try? s.run("UPDATE download_tasks SET thumb_local_path=? WHERE id=?", bindings: [file.path, taskId])
                    }
                }
            }
        }
    }

    public func assetExists(_ task: DownloadTask) -> Bool {
        guard task.status == .completed, task.destType == "iosPhotos", let ref = task.destRef, !ref.isEmpty else {
            return task.status == .completed ? FileManager.default.fileExists(atPath: DownloadDB.partialFileURL(taskId: task.id).path) : false
        }
        let fetched = PHAsset.fetchAssets(withLocalIdentifiers: [ref], options: nil)
        return fetched.firstObject != nil
    }

    /// Export PHAsset to a playable local file URL for MobileVLCKit offline playback (LRU 2 temp files reused).
    public func playableFileURL(for task: DownloadTask) async throws -> URL {
        let partial = DownloadDB.partialFileURL(taskId: task.id)
        if FileManager.default.fileExists(atPath: partial.path) {
            let sz = DownloadDB.shared.partialBytes(taskId: task.id)
            if sz > 0 { return partial } // Play complete sandbox file directly when available
        }

        let playDir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first!
            .appendingPathComponent("PlaybackTemp", isDirectory: true)
        try FileManager.default.createDirectory(at: playDir, withIntermediateDirectories: true)
        let targetURL = playDir.appendingPathComponent("\(task.id)_\(FileNamer.sanitizeToken(task.fileName))")

        if let expected = task.fileSizeSaved,
           let attrs = try? FileManager.default.attributesOfItem(atPath: targetURL.path),
           let sz = attrs[.size] as? NSNumber, sz.int64Value == expected {
            return targetURL // Instant cache hit!
        }

        guard task.destType == "iosPhotos", let ref = task.destRef else {
            throw ExportFailure.partialMissing
        }
        let fetched = PHAsset.fetchAssets(withLocalIdentifiers: [ref], options: nil)
        guard let asset = fetched.firstObject else { throw ExportFailure.partialMissing }
        let resources = PHAssetResource.assetResources(for: asset)
        guard let resource = resources.first else { throw ExportFailure.partialMissing }

        if FileManager.default.fileExists(atPath: targetURL.path) {
            try FileManager.default.removeItem(at: targetURL)
        }
        FileManager.default.createFile(atPath: targetURL.path, contents: nil)
        let handle = try FileHandle(forWritingTo: targetURL)
        defer { try? handle.close() }

        let options = PHAssetResourceRequestOptions()
        options.isNetworkAccessAllowed = true
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            PHAssetResourceManager.default().requestData(for: resource, options: options, dataReceivedHandler: { data in
                do {
                    try handle.write(contentsOf: data)
                } catch {
                    DiagnosticsKit.shared.log("export", "播放缓存写盘失败: \(error.localizedDescription)")
                }
            }, completionHandler: { error in
                if let error { cont.resume(throwing: error) } else { cont.resume() }
            })
        }

        prunePlaybackTempDir(keepURL: targetURL, keepMax: 2)
        return targetURL
    }

    private func prunePlaybackTempDir(keepURL: URL, keepMax: Int) {
        let dir = keepURL.deletingLastPathComponent()
        guard let urls = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey]) else { return }
        let sorted = urls.sorted { a, b in
            let da = (try? a.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let db = (try? b.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return da > db
        }
        for old in sorted.dropFirst(keepMax) where old.path != keepURL.path {
            try? FileManager.default.removeItem(at: old)
        }
    }

    /// Delete completed PhotoKit assets via system confirmation. On cancel -> do NOT delete DB rows (AC-27).
    /// Returns (deletedCount, userCancelled).
    public func deleteTasksRecordsOrAssets(_ tasks: [DownloadTask], deleteOriginalFiles: Bool) async -> (Int, Bool) {
        guard deleteOriginalFiles else {
            for t in tasks {
                if let p = t.thumbLocalPath { try? FileManager.default.removeItem(atPath: p) }
            }
            DownloadDB.shared.delete(ids: tasks.map { $0.id })
            return (tasks.count, false)
        }

        var photoIds: [String] = []
        var dbIdsToDelete: [String] = []

        for t in tasks {
            if t.status == .completed, t.destType == "iosPhotos", let ref = t.destRef {
                photoIds.append(ref)
            } else {
                // Non-completed or non-photo records -> sandbox cleanup + DB delete
                dbIdsToDelete.append(t.id)
            }
        }

        var photoAssetIdsToDeleteInDB: [String] = []
        if !photoIds.isEmpty {
            let fetched = PHAsset.fetchAssets(withLocalIdentifiers: photoIds, options: nil)
            var assets: [PHAsset] = []
            fetched.enumerateObjects { asset, _, _ in assets.append(asset) }

            if !assets.isEmpty {
                do {
                    try await performChanges {
                        PHAssetChangeRequest.deleteAssets(assets as NSArray)
                    }
                    // User confirmed deletion in system dialog -> delete corresponding records
                    for t in tasks where t.destRef != nil && photoIds.contains(t.destRef!) {
                        photoAssetIdsToDeleteInDB.append(t.id)
                    }
                } catch {
                    // User cancelled or system denied -> keep ALL records unchanged (AC-27)!
                    DiagnosticsKit.shared.log("export", "系统删除被取消或失败，App 记录全部保留: \(error.localizedDescription)")
                    return (0, true)
                }
            } else {
                // External asset already missing -> record is safe to remove (原文件不存在，清除记录)
                for t in tasks where t.destRef != nil && photoIds.contains(t.destRef!) {
                    photoAssetIdsToDeleteInDB.append(t.id)
                }
            }
        }

        let allToDelete = dbIdsToDelete + photoAssetIdsToDeleteInDB
        for t in tasks where allToDelete.contains(t.id) {
            if let p = t.thumbLocalPath { try? FileManager.default.removeItem(atPath: p) }
            DownloadDB.removePartialFile(taskId: t.id)
        }
        DownloadDB.shared.delete(ids: allToDelete)
        return (allToDelete.count, false)
    }

    public func cleanPlaybackTempCache() {
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first!
            .appendingPathComponent("PlaybackTemp", isDirectory: true)
        try? FileManager.default.removeItem(at: dir)
    }
}
