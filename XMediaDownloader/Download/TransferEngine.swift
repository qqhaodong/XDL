import Foundation

/// Streaming Range resume downloader using URLSessionDataTask + offset FileHandle to sandbox `.part`.
/// Never sends cross-site Referer and never attaches X cookies.
final class TransferWorker: NSObject, URLSessionDataDelegate {
    enum WorkerOutcome {
        case finished
        case cancelledByPause
        case httpError(status: Int)
        case needUrlRefresh // 403 direct link expired
        case needImageFallback // image 403/404 -> next tier
        case rangeMismatch // 206 start mismatch -> reset once from 0
        case transientError(String)
    }

    struct ProgressEvent {
        var downloadedBytes: Int64
        var totalBytes: Int64
        var speedBytesPerSec: Double
    }

    let taskId: String
    private var urlSession: URLSession?
    private var dataTask: URLSessionDataTask?
    private var fileHandle: FileHandle?
    private let stateLock = NSLock()
    private var cancelRequested = false
    private var outcome: WorkerOutcome?
    private var completedDelivered = false

    private var plan = TransferPlan(action: .overwriteTruncate, writeOffset: 0, totalBytes: -1)
    private var writeOffset: Int64 = 0
    private var lastProgressEmitTime: TimeInterval = 0
    private var lastDbFlushTime: TimeInterval = 0
    private var windowStartTime: TimeInterval = Date().timeIntervalSince1970
    private var windowStartBytes: Int64 = 0
    private var lastMeasuredSpeed: Double = 0

    private let partURL: URL
    private var remoteURL: URL
    private let imageFallbackList: [String]
    private var imageTierIndex: Int
    private let initialResetOffsetOnce: Bool

    private var onProgress: (ProgressEvent) -> Void
    private var onFinish: (WorkerOutcome) -> Void
    private var localBytesStart: Int64

    init(
        taskId: String,
        remoteUrl: String,
        imageFallbackUrls: [String],
        startTier: Int,
        initialLocalBytes: Int64,
        resetOffsetOnce: Bool,
        onProgress: @escaping (ProgressEvent) -> Void,
        onFinish: @escaping (WorkerOutcome) -> Void
    ) {
        self.taskId = taskId
        self.partURL = DownloadDB.partialFileURL(taskId: taskId)
        self.remoteURL = URL(string: remoteUrl) ?? URL(string: "https://video.twimg.com/invalid")!
        self.imageFallbackList = imageFallbackUrls.isEmpty ? [remoteUrl] : imageFallbackUrls
        self.imageTierIndex = max(0, min(startTier, imageFallbackUrls.isEmpty ? 0 : imageFallbackUrls.count - 1))
        self.localBytesStart = initialLocalBytes
        self.initialResetOffsetOnce = resetOffsetOnce
        self.onProgress = onProgress
        self.onFinish = onFinish
        super.init()
    }

    func start() {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.httpCookieStorage = nil
        cfg.httpShouldSetCookies = false
        cfg.httpCookieAcceptPolicy = .never
        cfg.urlCache = nil
        cfg.timeoutIntervalForRequest = 30
        cfg.timeoutIntervalForResource = 0
        let opQ = OperationQueue()
        opQ.maxConcurrentOperationCount = 1
        let s = URLSession(configuration: cfg, delegate: self, delegateQueue: opQ)
        self.urlSession = s

        buildAndStartRequest(fromOffset: localBytesStart)
    }

    private func buildAndStartRequest(fromOffset offset: Int64) {
        var req = URLRequest(url: remoteURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        req.httpMethod = "GET"
        req.setValue(AppConstants.userAgent, forHTTPHeaderField: "User-Agent")
        req.setValue(AppConstants.acceptHeaderValue, forHTTPHeaderField: "Accept")
        req.setValue(nil, forHTTPHeaderField: "Referer")
        req.setValue(nil, forHTTPHeaderField: "Cookie")
        if offset > 0 {
            req.setValue("bytes=\(offset)-", forHTTPHeaderField: "Range")
        }
        let dt = urlSession?.dataTask(with: req)
        self.dataTask = dt
        dt?.resume()
    }

    func requestCancel() {
        stateLock.lock()
        cancelRequested = true
        let task = dataTask
        stateLock.unlock()
        task?.cancel()
    }

    private func isCancelled() -> Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return cancelRequested
    }

    private func deliverOnce(_ result: WorkerOutcome) {
        stateLock.lock()
        if completedDelivered {
            stateLock.unlock()
            return
        }
        completedDelivered = true
        stateLock.unlock()

        try? fileHandle?.close()
        fileHandle = nil
        let s = urlSession
        urlSession = nil
        s?.finishTasksAndInvalidate()
        onFinish(result)
    }

    // MARK: - URLSessionDataDelegate

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse, completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        if isCancelled() {
            completionHandler(.cancel)
            deliverOnce(.cancelledByPause)
            return
        }
        guard let http = response as? HTTPURLResponse else {
            completionHandler(.cancel)
            deliverOnce(.transientError("非 HTTP 响应"))
            return
        }

        let status = http.statusCode
        let contentLength = http.value(forHTTPHeaderField: "Content-Length")
        let contentRange = http.value(forHTTPHeaderField: "Content-Range")
        let localOnDisk = DownloadDB.shared.partialBytes(taskId: taskId)

        if status == 403 {
            completionHandler(.cancel)
            // For images we follow fallback ladder before refreshing URL; videos refresh direct link via ParseEngine.
            if !imageFallbackList.isEmpty && imageTierIndex < imageFallbackList.count - 1 && imageFallbackList.count > 1 {
                deliverOnce(.needImageFallback)
            } else {
                deliverOnce(.needUrlRefresh)
            }
            return
        }
        if status == 404, !imageFallbackList.isEmpty, imageTierIndex < imageFallbackList.count - 1 {
            completionHandler(.cancel)
            deliverOnce(.needImageFallback)
            return
        }

        if status != 200 && status != 206 {
            completionHandler(.cancel)
            deliverOnce(.httpError(status: status))
            return
        }

        do {
            let p = try RangeSupport.makePlan(statusCode: status, localBytes: localOnDisk, contentLength: contentLength, contentRange: contentRange)
            self.plan = p
            self.writeOffset = p.writeOffset

            let fm = FileManager.default
            if p.action == .overwriteTruncate || !fm.fileExists(atPath: partURL.path) {
                fm.createFile(atPath: partURL.path, contents: nil)
            }
            let fh = try FileHandle(forWritingTo: partURL)
            try fh.seek(toOffset: UInt64(p.writeOffset))
            self.fileHandle = fh

            // Ensure excluded from iCloud backup
            var mutableUrl = partURL
            var rv = URLResourceValues()
            rv.isExcludedFromBackup = true
            try? mutableUrl.setResourceValues(rv)

            windowStartTime = Date().timeIntervalSince1970
            windowStartBytes = p.writeOffset
            lastMeasuredSpeed = 0
            lastDbFlushTime = Date().timeIntervalSince1970
            lastProgressEmitTime = lastDbFlushTime

            if p.action == .overwriteTruncate && localOnDisk > 0 {
                DiagnosticsKit.shared.log("download", "服务端返回 200 忽略 Range，已清空重下 task=\(taskId)")
            }

            completionHandler(.allow)
            onProgress(ProgressEvent(downloadedBytes: p.writeOffset, totalBytes: p.totalBytes, speedBytesPerSec: 0))
        } catch RangePlanError.rangeStartMismatch {
            completionHandler(.cancel)
            deliverOnce(.rangeMismatch)
        } catch {
            completionHandler(.cancel)
            deliverOnce(.transientError(error.localizedDescription))
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        if isCancelled() {
            dataTask.cancel()
            deliverOnce(.cancelledByPause)
            return
        }
        guard let fh = fileHandle else { return }
        do {
            try fh.write(contentsOf: data)
            writeOffset += Int64(data.count)

            let now = Date().timeIntervalSince1970
            let elapsed = now - windowStartTime
            // UI updates and speed samples run on different intervals. Keep the last complete sample.
            if elapsed >= 0.8 {
                lastMeasuredSpeed = Double(writeOffset - windowStartBytes) / elapsed
                windowStartTime = now
                windowStartBytes = writeOffset
            }

            if now - lastProgressEmitTime >= Double(AppConstants.progressUiThrottleMs) / 1000.0 {
                lastProgressEmitTime = now
                onProgress(ProgressEvent(downloadedBytes: writeOffset, totalBytes: plan.totalBytes, speedBytesPerSec: lastMeasuredSpeed))
            }
            if now - lastDbFlushTime >= Double(AppConstants.progressDbFlushMs) / 1000.0 {
                lastDbFlushTime = now
                DownloadDB.shared.updateProgress(id: taskId, downloadedBytes: writeOffset, totalBytes: plan.totalBytes)
            }
        } catch {
            dataTask.cancel()
            deliverOnce(.transientError("写盘失败: \(error.localizedDescription)"))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let fh = fileHandle {
            try? fh.synchronize()
            try? fh.close()
            fileHandle = nil
        }

        if isCancelled() {
            DownloadDB.shared.updateProgress(id: taskId, downloadedBytes: DownloadDB.shared.partialBytes(taskId: taskId), totalBytes: plan.totalBytes)
            deliverOnce(.cancelledByPause)
            return
        }

        let actual = DownloadDB.shared.partialBytes(taskId: taskId)
        if let error {
            let ns = error as NSError
            if ns.code == NSURLErrorCancelled {
                deliverOnce(.cancelledByPause)
                return
            }
            // Persist real progress on interruption
            DownloadDB.shared.updateProgress(id: taskId, downloadedBytes: actual, totalBytes: plan.totalBytes)
            deliverOnce(.transientError(error.localizedDescription))
            return
        }

        // Early EOF check: server closed stream before full total
        if plan.totalBytes > 0 && actual < plan.totalBytes {
            DownloadDB.shared.updateProgress(id: taskId, downloadedBytes: actual, totalBytes: plan.totalBytes)
            deliverOnce(.transientError("传输提前中断（\(actual)/\(plan.totalBytes)）"))
            return
        }

        DownloadDB.shared.updateProgress(id: taskId, downloadedBytes: actual, totalBytes: plan.totalBytes)
        deliverOnce(.finished)
    }

    func advanceImageTier() -> (url: String, startOffset: Int64)? {
        guard imageTierIndex + 1 < imageFallbackList.count else { return nil }
        imageTierIndex += 1
        // Switching image name tier changes byte content -> MUST restart from 0
        DownloadDB.removePartialFile(taskId: taskId)
        let url = imageFallbackList[imageTierIndex]
        self.remoteURL = URL(string: url) ?? self.remoteURL
        self.localBytesStart = 0
        return (url, 0)
    }

    func restartForRangeMismatchOnce() -> Bool {
        DownloadDB.removePartialFile(taskId: taskId)
        self.localBytesStart = 0
        return true
    }
}
