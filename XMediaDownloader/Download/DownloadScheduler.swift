import Foundation
import Combine
import Network
import UIKit

private final class CancelToken {
    private let lock = NSLock()
    private var cancelled = false
    private var cancelHandlers: [() -> Void] = []

    var isCancelled: Bool {
        lock.lock(); defer { lock.unlock() }
        return cancelled
    }

    func cancel() {
        lock.lock()
        cancelled = true
        let handlers = cancelHandlers
        cancelHandlers.removeAll()
        lock.unlock()
        handlers.forEach { $0() }
    }

    func onCancel(_ handler: @escaping () -> Void) {
        lock.lock()
        if cancelled {
            lock.unlock()
            handler()
            return
        }
        cancelHandlers.append(handler)
        lock.unlock()
    }
}

@MainActor
public final class DownloadScheduler: ObservableObject {
    public static let shared = DownloadScheduler()

    @Published public private(set) var tasks: [DownloadTask] = []
    @Published public var speeds: [String: Double] = [:]

    public var onTasksChanged: (([String]) -> Void)? // changed tweetIds for JS blue dot sync
    public var onToast: ((String) -> Void)?

    private var activeLoops: Set<String> = []
    private var probed = Set<String>()
    private var probing = 0

    private func probeSizes() {
        guard isOnline, !SettingsStore.shared.settings.wifiOnly || (pathKnown && isOnWiFi) else { return }
        for task in activeTasks {
            if probing >= 2 { break }
            guard task.status == .paused || task.status == .queued,
                  task.downloadedBytes == 0, task.totalBytes <= 0, !task.pendingSave,
                  !activeLoops.contains(task.id), !probed.contains(task.id) else { continue }
            let url = task.kind == .image ? RangeSupport.imageFallbackLadder(from: task.remoteUrl).first : task.remoteUrl
            guard let url, let remote = URL(string: url) else { continue }
            probed.insert(task.id)
            probing += 1
            SizeProbe(url: remote) { [weak self] bytes in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.probing -= 1
                    defer { self.probeSizes() }
                    guard let bytes, bytes > 0, !self.activeLoops.contains(task.id),
                          let current = DownloadDB.shared.fetch(id: task.id),
                          current.status == .paused || current.status == .queued,
                          current.remoteUrl == task.remoteUrl, current.downloadedBytes == 0,
                          current.totalBytes <= 0, !current.pendingSave else { return }
                    DownloadDB.shared.updateProgress(id: task.id, downloadedBytes: 0, totalBytes: bytes)
                    self.refreshFromDB()
                }
            }.start()
        }
    }
    private var cancelTokens: [String: CancelToken] = [:]
    private var ignoreWifiOnceIds: Set<String> = []
    private var isOnWiFi: Bool = true
    private var pathKnown = false
    private var isOnline: Bool = true
    private let pathMonitor = NWPathMonitor()
    private let monitorQueue = DispatchQueue(label: "xdl.net.monitor")
    private var settingsCancellable: AnyCancellable?
    private var progressTimer: Timer?
    private var initialized = false

    private init() {
        settingsCancellable = SettingsStore.shared.settingsSubject
            .receive(on: DispatchQueue.main)
            .sink { [weak self] newSettings in
                self?.handleSettingsChange(newSettings)
            }
    }

    public func startIfNeeded() {
        guard !initialized else { return }
        initialized = true

        // Reconcile sandbox .part bytes with DB before starting any transfers
        let s = SettingsStore.shared.settings
        DownloadDB.shared.reconcileOnLaunch(autoDownload: s.autoDownload, wifiSatisfied: !s.wifiOnly || isOnWiFi)
        refreshFromDB()

        pathMonitor.pathUpdateHandler = { [weak self] path in
            let wifi = path.usesInterfaceType(.wifi)
            let online = path.status == .satisfied
            Task { @MainActor [weak self] in
                guard let self else { return }
                let prevOnline = self.isOnline
                let prevWifi = self.isOnWiFi
                self.isOnline = online
                self.pathKnown = true
                self.isOnWiFi = wifi
                self.handleNetworkChange(prevOnline: prevOnline, prevWifi: prevWifi)
                self.probeSizes()
            }
        }
        pathMonitor.start(queue: monitorQueue)

        // Throttled UI tick (500ms) pulls latest DB fields without row jitter (stable createdAt DESC order)
        progressTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, !self.activeLoops.isEmpty else { return }
                self.refreshFromDB()
            }
        }

        // Restore eligible tasks after launch reconciliation
        kick()
        // Auto-export pendingSave tasks if album permission is already available
        Task { await autoExportPendingReadyTasks() }
    }

    public func refreshFromDB() {
        let newList = DownloadDB.shared.fetchAll()
        // Preserve strict list order: active by createdAt DESC (status changes never reorder), completed by completedAt DESC
        let activeOldOrder = tasks.filter { !$0.isCompleted }.map { $0.id }
        var newActive = newList.filter { !$0.isCompleted }
        // Only pin previously-visible rows to their prior positions to avoid jumpiness
        _ = activeOldOrder
        newActive.sort { $0.createdAt > $1.createdAt }
        let done = newList.filter { $0.isCompleted }.sorted { ($0.completedAt ?? 0) > ($1.completedAt ?? 0) }
        tasks = newActive + done
    }

    public var activeTasks: [DownloadTask] { tasks.filter { !$0.isCompleted } }
    public var completedTasks: [DownloadTask] { tasks.filter { $0.isCompleted } }
    public var activeCount: Int { activeTasks.count }
    public var completedCount: Int { completedTasks.count }

    private func changedTweetIds() -> [String] {
        Array(Set(tasks.map { $0.tweetId }))
    }

    // MARK: - Settings reactions (D6 red lines)

    private func handleSettingsChange(_ newSettings: AppSettings) {
        // IMPORTANT: `autoDownload` is NEVER applied to existing tasks here!
        if newSettings.wifiOnly && !isOnWiFi {
            for t in activeTasks where t.status == .queued || t.status == .downloading || t.status == .preparing {
                if !ignoreWifiOnceIds.contains(t.id) {
                    moveToWaitingWifi(t.id)
                }
            }
        } else if !newSettings.wifiOnly {
            for t in activeTasks where t.status == .waitingWifi {
                DownloadDB.shared.updateStatus(id: t.id, status: .queued, pauseReason: nil)
            }
        }
        refreshFromDB()
        kick() // Raising the limit never interrupts running tasks.
    }

    private func handleNetworkChange(prevOnline: Bool, prevWifi: Bool) {
        if prevOnline && !isOnline {
            // Pause network-dependent running tasks into paused(network) — auto-resume on recovery
            for id in activeLoops {
                guard let t = DownloadDB.shared.fetch(id: id) else { continue }
                DownloadDB.shared.updateStatus(id: id, status: .paused, pauseReason: .network, errorMessage: "网络连接已断开")
                cancelTokens[id]?.cancel()
            }
            refreshFromDB()
        } else if !prevOnline && isOnline {
            // Network restored: auto-resume ONLY non-user-paused network/system interrupted tasks
            for t in activeTasks where (t.pauseReason == .network || t.pauseReason == .system) && t.status == .paused {
                DownloadDB.shared.updateStatus(id: t.id, status: .queued, pauseReason: nil)
            }
            refreshFromDB()
            kick()
        }

        if prevWifi && !isOnWiFi && SettingsStore.shared.settings.wifiOnly {
            for t in activeTasks where t.status == .queued || t.status == .downloading || t.status == .preparing {
                if !ignoreWifiOnceIds.contains(t.id) { moveToWaitingWifi(t.id) }
            }
            refreshFromDB()
        } else if !prevWifi && isOnWiFi {
            for t in activeTasks where t.status == .waitingWifi || (t.pauseReason == .wifi && t.status == .paused) {
                DownloadDB.shared.updateStatus(id: t.id, status: .queued, pauseReason: nil)
            }
            refreshFromDB()
            kick()
        }
    }

    private func moveToWaitingWifi(_ id: String) {
        DownloadDB.shared.updateStatus(id: id, status: .waitingWifi, pauseReason: .wifi)
        cancelTokens[id]?.cancel()
        // The cancelled loop releases its slot after the file has closed.
    }

    // MARK: - Enqueue

    @discardableResult
    public func enqueueItems(_ items: [UnifiedMediaItem], sourceToast: Bool = true) -> BatchEnqueueResult {
        let selectable = items.filter { $0.isSelectable }
        if selectable.isEmpty {
            onToast?("所选媒体已在下载队列中")
            return BatchEnqueueResult(addedTasks: [], skippedCount: items.count, autoDownloadApplied: SettingsStore.shared.settings.autoDownload)
        }
        let auto = SettingsStore.shared.settings.autoDownload // Read ONCE at enqueue time
        let uid = SessionManager.shared.currentUserId ?? ""
        do {
            let result = try DownloadDB.shared.enqueueBatch(items: selectable, createdAt: Date(), autoDownload: auto, originUserId: uid)
            refreshFromDB()
            let tIds = Set(result.addedTasks.map { $0.tweetId })
            onTasksChanged?(Array(tIds))
            if auto { kick() } else { probeSizes() }
            if sourceToast && !result.addedTasks.isEmpty {
                onToast?(auto ? "已开始下载（\(result.addedTasks.count) 项）" : "已加入队列（暂停中）")
            }
            return result
        } catch {
            onToast?("加入队列失败：\(error.localizedDescription)")
            DiagnosticsKit.shared.log("download", "入队失败: \(error.localizedDescription)")
            return BatchEnqueueResult(addedTasks: [], skippedCount: items.count, autoDownloadApplied: auto)
        }
    }

    // MARK: - Pause / Resume / Batch

    public func pause(ids: [String]) {
        for id in ids {
            guard let t = DownloadDB.shared.fetch(id: id), t.canPause else { continue }
            DownloadDB.shared.updateStatus(id: id, status: .paused, pauseReason: .user, errorMessage: nil)
            cancelTokens[id]?.cancel()
            // Keep the slot until all writes have stopped, even on immediate resume.
        }
        refreshFromDB()
        onTasksChanged?(changedTweetIds())
        kick()
    }

    public static func needsCellularConfirm(ids: [String], wifiOnly: Bool, isOnWiFi: Bool) -> Bool {
        return wifiOnly && !isOnWiFi && !ids.isEmpty
    }

    public func needsCellularConfirmation(ids: [String]) -> Bool {
        return DownloadScheduler.needsCellularConfirm(ids: ids, wifiOnly: SettingsStore.shared.settings.wifiOnly, isOnWiFi: isOnWiFi)
    }

    public func resumeManual(ids: [String], ignoreWifiOnce: Bool = false) {
        for id in ids {
            // The state can change while the cellular confirmation is on screen.
            guard let t = DownloadDB.shared.fetch(id: id), t.canResumeOrRetry || t.status == .pendingAuth else { continue }
            ignoreWifiOnceIds.remove(id)
            if ignoreWifiOnce { ignoreWifiOnceIds.insert(id) }

            // Manual trigger always works regardless of autoDownload OFF (AC-24)
            if t.pendingSave {
                DownloadDB.shared.updateStatus(id: id, status: .pendingAuth, pauseReason: nil, pendingSave: true)
                Task { await exportTaskNow(id: id) }
                continue
            }
            if t.status == .waitingWifi && SettingsStore.shared.settings.wifiOnly && !isOnWiFi && !ignoreWifiOnce {
                // Keep waiting Wi-Fi; UI confirm handles one-time cellular override
                continue
            }
            DownloadDB.shared.updateStatus(id: id, status: .queued, pauseReason: nil, errorCode: nil, errorMessage: nil, pendingSave: false)
        }
        refreshFromDB()
        kick()
        onTasksChanged?(changedTweetIds())
    }

    public func authorizeAndSave(id: String) async {
        await exportTaskNow(id: id, requestPermissionIfNeeded: true)
    }

    public func onAppBecameActive() {
        if StorageExporter.shared.hasFullPermission() {
            Task { await autoExportPendingReadyTasks() }
        }
        // Also auto-resume tasks paused due to network if online
        if isOnline {
            for t in activeTasks where t.status == .paused && (t.pauseReason == .network || t.pauseReason == .system) {
                DownloadDB.shared.updateStatus(id: t.id, status: .queued, pauseReason: nil)
            }
            kick()
            refreshFromDB()
        }
    }

    private func autoExportPendingReadyTasks() async {
        let candidates = activeTasks.filter { $0.pendingSave && $0.status == .pendingAuth }
        guard !candidates.isEmpty else { return }
        if StorageExporter.shared.hasFullPermission() {
            for t in candidates {
                await exportTaskNow(id: t.id, requestPermissionIfNeeded: false)
            }
        }
    }

    private func exportTaskNow(id: String, requestPermissionIfNeeded: Bool = true) async {
        guard let task = DownloadDB.shared.fetch(id: id) else { return }
        guard task.pendingSave || task.status == .pendingAuth else { return }

        DownloadDB.shared.updateStatus(id: id, status: .saving, pauseReason: nil, pendingSave: true)
        refreshFromDB()

        do {
            if !StorageExporter.shared.hasFullPermission() {
                if requestPermissionIfNeeded {
                    _ = await StorageExporter.shared.requestReadWritePermission()
                }
            }
            guard StorageExporter.shared.hasFullPermission() else {
                DownloadDB.shared.updateStatus(id: id, status: .pendingAuth, pauseReason: nil, errorCode: "album_denied", errorMessage: "需要相册读写权限以保存到 x download", pendingSave: true)
                refreshFromDB()
                onToast?("请在系统设置开启相册完全访问权限后点「授权并保存」")
                return
            }
            _ = try await StorageExporter.shared.exportTaskToAlbum(task)
            onToast?("已保存到照片相簿「x download」")
            DiagnosticsKit.shared.log("download", "零流量导出完成 task=\(id)")
        } catch let ef as ExportFailure {
            let msg = ef.errorDescription ?? "导出失败"
            let isPerm: Bool = {
                if case .permissionDenied = ef { return true }
                return false
            }()
            if isPerm {
                DownloadDB.shared.updateStatus(id: id, status: .pendingAuth, pauseReason: nil, errorMessage: msg, pendingSave: true)
            } else {
                DownloadDB.shared.updateStatus(id: id, status: .failed, pauseReason: nil, errorMessage: msg, pendingSave: true)
            }
        } catch {
            DownloadDB.shared.updateStatus(id: id, status: .failed, pauseReason: nil, errorMessage: error.localizedDescription, pendingSave: true)
        }
        refreshFromDB()
        onTasksChanged?(changedTweetIds())
    }

    /// Delete tasks (single or batch). Active tasks stop transfer + delete .part; completed tasks follow AC-27 PhotoKit flow.
    public func deleteTasks(ids: [String], deleteOriginalFiles: Bool) async -> Bool {
        let selected = tasks.filter { ids.contains($0.id) }
        let activeOnes = selected.filter { !$0.isCompleted }
        let completedOnes = selected.filter { $0.isCompleted }

        for t in activeOnes {
            cancelTokens[t.id]?.cancel()
            probed.remove(t.id)
            cancelTokens.removeValue(forKey: t.id)
            activeLoops.remove(t.id)
            DownloadDB.removePartialFile(taskId: t.id)
        }
        if !activeOnes.isEmpty {
            DownloadDB.shared.delete(ids: activeOnes.map { $0.id })
        }

        var allCancelled = false
        if !completedOnes.isEmpty {
            let res = await StorageExporter.shared.deleteTasksRecordsOrAssets(completedOnes, deleteOriginalFiles: deleteOriginalFiles)
            allCancelled = res.1
            if res.1 { onToast?("已取消删除，原文件与下载记录均保留") }
        }

        refreshFromDB()
        onTasksChanged?(changedTweetIds())
        kick()
        return !allCancelled
    }

    public static func summary(ids: [String], candidates: [DownloadTask], predicate: (DownloadTask) -> Bool) -> BatchSummary {
        let chosen = candidates.filter { ids.contains($0.id) }
        let ok = chosen.filter(predicate).count
        return BatchSummary(totalSelected: chosen.count, actionableCount: ok, skippedCount: chosen.count - ok)
    }

    // MARK: - Scheduling & Worker Loops

    public func kick() {
        let settings = SettingsStore.shared.settings
        guard isOnline else { return }

        defer { probeSizes() }
        let runningCount = activeLoops.count
        let maxConcurrent = min(5, settings.maxConcurrentDownloads)
        var slots = max(0, maxConcurrent - runningCount)
        if slots == 0 { return }

        let queued = activeTasks.filter { $0.status == .queued }.sorted { $0.createdAt < $1.createdAt } // FIFO
        for t in queued {
            if slots <= 0 { break }
            if activeLoops.contains(t.id) { continue }
            if settings.wifiOnly && !isOnWiFi && !ignoreWifiOnceIds.contains(t.id) {
                moveToWaitingWifi(t.id)
                continue
            }
            slots -= 1
            startLoop(taskId: t.id)
        }
        refreshFromDB()
    }

    private func startLoop(taskId: String) {
        guard !activeLoops.contains(taskId) else { return }
        let token = CancelToken()
        activeLoops.insert(taskId)
        cancelTokens[taskId] = token
        DownloadDB.shared.updateStatus(id: taskId, status: .preparing, pauseReason: nil, errorCode: nil, errorMessage: nil)

        Task { [weak self] in
            await self?.runWorkerLoop(taskId: taskId, token: token)
        }
    }

    private func runWorkerLoop(taskId: String, token: CancelToken) async {
        var refresh403Count = 0
        var transientRetries = 0
        var rangeMismatchResets = 0
        var imageTier = 0

        func finishLoopCleanup() {
            Task { @MainActor [weak self] in
                guard let self, self.cancelTokens[taskId] === token else { return }
                self.activeLoops.remove(taskId)
                self.cancelTokens.removeValue(forKey: taskId)
                self.speeds.removeValue(forKey: taskId)
                self.refreshFromDB()
                self.onTasksChanged?(self.changedTweetIds())
                self.kick()
            }
        }
        defer { finishLoopCleanup() }

        while !token.isCancelled {
            guard let task = DownloadDB.shared.fetch(id: taskId), !task.isCompleted else { return }
            if task.status == .paused && (task.pauseReason == .user || task.pauseReason == .autoStartOff) {
                return
            }
            if task.status == .waitingWifi {
                return
            }

            // Check if Stage A bytes are already 100% on disk (or pendingSave) -> go straight to export without network
            let partBytes = DownloadDB.shared.partialBytes(taskId: taskId)
            let bytesComplete = task.totalBytes > 0 && partBytes == task.totalBytes
            if task.pendingSave || bytesComplete {
                DownloadDB.shared.updateStatus(id: taskId, status: .saving, pauseReason: nil, pendingSave: true)
                await MainActor.run { self.refreshFromDB() }
                _ = await performStageBExport(taskId: taskId)
                // Permission denied or IO error -> remains pendingAuth/failed, never loop back to network
                return
            }

            if !isOnline {
                DownloadDB.shared.updateStatus(id: taskId, status: .paused, pauseReason: .network, errorMessage: "网络连接已断开")
                return
            }
            let settings = SettingsStore.shared.settings
            if settings.wifiOnly && !isOnWiFi && !ignoreWifiOnceIds.contains(taskId) {
                moveToWaitingWifiOnWorker(taskId)
                return
            }

            // Prepare request URL (video directUrl or image ladder tier)
            var requestURLString = task.remoteUrl
            if task.kind == .image {
                let ladder = RangeSupport.imageFallbackLadder(from: task.remoteUrl)
                requestURLString = ladder[min(imageTier, ladder.count - 1)]
            }

            DownloadDB.shared.updateStatus(id: taskId, status: .downloading, pauseReason: nil, errorMessage: nil, pendingSave: false)
            await MainActor.run { self.refreshFromDB() }

            let workerOutcome = await runSingleWorkerAttempt(
                taskId: taskId,
                urlString: requestURLString,
                isImage: task.kind == .image,
                imageTiers: task.kind == .image ? RangeSupport.imageFallbackLadder(from: task.remoteUrl) : [],
                startTier: imageTier,
                forceFull: rangeMismatchResets > 0,
                token: token
            )

            if token.isCancelled { return }

            switch workerOutcome {
            case .finished:
                DownloadDB.shared.updateStatus(id: taskId, status: .saving, pauseReason: nil, pendingSave: true)
                await MainActor.run { self.refreshFromDB() }
                let ok = await performStageBExport(taskId: taskId)
                return // Loop ends here whether export succeeded or went pendingAuth (both stop network)

            case .cancelledByPause:
                // Pause/resume may have started a newer loop for this id. Leave its DB state alone.
                return

            case .needUrlRefresh:
                if task.kind.isVideoLike, refresh403Count < AppConstants.directUrlRefreshMaxRetries {
                    refresh403Count += 1
                    do {
                        let newUrl = try await ParseEngine.shared.refreshedURL(
                            tweetUrl: task.tweetUrl,
                            mediaIndex: task.videoIndex ?? 1,
                            quality: task.quality
                        )
                        DownloadDB.shared.updateRemoteURL(id: taskId, remoteUrl: newUrl)
                        continue // Resume from current .part offset with refreshed URL
                    } catch {
                        // Transient upstream failure during refresh -> limited backoff
                        if transientRetries < AppConstants.httpRetryMaxCount {
                            transientRetries += 1
                            let delay = AppConstants.httpRetryBackoffMs[min(transientRetries - 1, AppConstants.httpRetryBackoffMs.count - 1)]
                            try? await Task.sleep(nanoseconds: UInt64(delay) * 1_000_000)
                            continue
                        }
                        DownloadDB.shared.updateStatus(id: taskId, status: .failed, pauseReason: nil, errorCode: "upstream_error", errorMessage: "直链刷新失败，请重试")
                        return
                    }
                }
                DownloadDB.shared.updateStatus(id: taskId, status: .failed, pauseReason: nil, errorCode: "http_403", errorMessage: "链接已失效，请重试")
                return

            case .needImageFallback:
                let ladder = RangeSupport.imageFallbackLadder(from: task.remoteUrl)
                if task.kind == .image, imageTier + 1 < ladder.count {
                    imageTier += 1
                    // Different image tier bytes differ -> MUST clear .part and restart from byte 0
                    DownloadDB.removePartialFile(taskId: taskId)
                    DownloadDB.shared.updateProgress(id: taskId, downloadedBytes: 0, totalBytes: -1)
                    DownloadDB.shared.updateRemoteURL(id: taskId, remoteUrl: ladder[imageTier])
                    continue
                }
                DownloadDB.shared.updateStatus(id: taskId, status: .failed, pauseReason: nil, errorCode: "http_404", errorMessage: "图片原图不可用（已尝试全部清晰度档位）")
                return

            case .rangeMismatch:
                if rangeMismatchResets == 0 {
                    rangeMismatchResets += 1
                    DownloadDB.removePartialFile(taskId: taskId)
                    DownloadDB.shared.updateProgress(id: taskId, downloadedBytes: 0, totalBytes: -1)
                    continue
                }
                DownloadDB.shared.updateStatus(id: taskId, status: .failed, pauseReason: nil, errorCode: "range_mismatch", errorMessage: "续传对齐异常，请重试")
                return

            case .httpError(let status):
                if status >= 500 && transientRetries < AppConstants.httpRetryMaxCount {
                    transientRetries += 1
                    let delay = AppConstants.httpRetryBackoffMs[min(transientRetries - 1, AppConstants.httpRetryBackoffMs.count - 1)]
                    try? await Task.sleep(nanoseconds: UInt64(delay) * 1_000_000)
                    continue
                }
                DownloadDB.shared.updateStatus(id: taskId, status: .failed, pauseReason: nil, errorCode: "http_\(status)", errorMessage: "下载返回 HTTP \(status)")
                return

            case .transientError(let msg):
                if !isOnline {
                    DownloadDB.shared.updateStatus(id: taskId, status: .paused, pauseReason: .network, errorMessage: "网络连接已断开")
                    return
                }
                if transientRetries < AppConstants.httpRetryMaxCount {
                    transientRetries += 1
                    let delay = AppConstants.httpRetryBackoffMs[min(transientRetries - 1, AppConstants.httpRetryBackoffMs.count - 1)]
                    try? await Task.sleep(nanoseconds: UInt64(delay) * 1_000_000)
                    continue
                }
                DownloadDB.shared.updateStatus(id: taskId, status: .failed, pauseReason: nil, errorCode: "network_error", errorMessage: "网络中断：\(msg)")
                return
            }
        }
    }

    private func moveToWaitingWifiOnWorker(_ id: String) {
        DownloadDB.shared.updateStatus(id: id, status: .waitingWifi, pauseReason: .wifi)
    }

    private func performStageBExport(taskId: String) async -> Bool {
        guard let task = DownloadDB.shared.fetch(id: taskId) else { return false }

        if !StorageExporter.shared.hasFullPermission() {
            // Do not pop permission dialog from background when not user-initiated if status already pendingAuth?
            // PRD: first export can request system permission; user deny -> pendingAuth with zero re-download.
            _ = await StorageExporter.shared.requestReadWritePermission()
        }
        guard StorageExporter.shared.hasFullPermission() else {
            DownloadDB.shared.updateStatus(id: taskId, status: .pendingAuth, pauseReason: nil, errorCode: "album_denied", errorMessage: "需相册权限才能保存到 “x download” 相簿", pendingSave: true)
            await MainActor.run { self.refreshFromDB(); self.onToast?("文件已下载到沙箱，授权相册后即可零流量保存") }
            return false
        }

        do {
            _ = try await StorageExporter.shared.exportTaskToAlbum(task)
            await MainActor.run {
                self.refreshFromDB()
                self.onTasksChanged?(self.changedTweetIds())
                if !(self.onTasksChanged == nil) {
                    // Show local notification when user may not be on Downloads tab
                }
                self.onToast?("已保存到「x download」相簿")
            }
            // Local notification if app not in foreground
            if UIApplication.shared.applicationState != .active {
                LocalNotifier.shared.notifyDownloadCompleted(fileName: task.fileName)
            }
            return true
        } catch let ef as ExportFailure {
            let isPerm: Bool = {
                if case .permissionDenied = ef { return true }
                return false
            }()
            if isPerm {
                DownloadDB.shared.updateStatus(id: taskId, status: .pendingAuth, pauseReason: nil, errorCode: "album_denied", errorMessage: ef.errorDescription, pendingSave: true)
            } else {
                DownloadDB.shared.updateStatus(id: taskId, status: .failed, pauseReason: nil, errorCode: "save_failed", errorMessage: ef.errorDescription, pendingSave: true)
            }
        } catch {
            DownloadDB.shared.updateStatus(id: taskId, status: .failed, pauseReason: nil, errorCode: "save_failed", errorMessage: "导出失败: \(error.localizedDescription)", pendingSave: true)
        }
        await MainActor.run { self.refreshFromDB() }
        return false
    }

    private func runSingleWorkerAttempt(
        taskId: String,
        urlString: String,
        isImage: Bool,
        imageTiers: [String],
        startTier: Int,
        forceFull: Bool,
        token: CancelToken
    ) async -> TransferWorker.WorkerOutcome {
        await withCheckedContinuation { cont in
            let lock = NSLock()
            var resumed = false
            let currentLocal = DownloadDB.shared.partialBytes(taskId: taskId)
            let worker = TransferWorker(
                taskId: taskId,
                remoteUrl: urlString,
                imageFallbackUrls: isImage ? imageTiers : [],
                startTier: startTier,
                initialLocalBytes: currentLocal,
                forceFull: forceFull,
                threads: SettingsStore.shared.settings.threadsPerDownload,
                onProgress: { [weak self] ev in
                    Task { @MainActor [weak self] in
                        guard let self else { return }
                        self.speeds[taskId] = ev.speedBytesPerSec
                    }
                },
                onFinish: { outcome in
                    lock.lock()
                    if resumed { lock.unlock(); return }
                    resumed = true
                    lock.unlock()
                    cont.resume(returning: outcome)
                }
            )
            token.onCancel { [weak worker] in
                worker?.requestCancel()
            }
            if token.isCancelled {
                worker.requestCancel()
            }
            worker.start()
        }
    }
}
