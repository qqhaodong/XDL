import Foundation

/// All sessions use this serial delegate queue for bookkeeping and ordered file writes.
/// Only requests with a slot are resumed. The FIFO is shared by downloads and size lookups.
private enum MediaRequests {
    static let queue: OperationQueue = {
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        return queue
    }()
    private static var running = Set<URLSessionTask>()
    private static var waiting = [URLSessionTask]()

    static func enqueue(_ task: URLSessionTask) {
        waiting.append(task)
        pump()
    }

    static func complete(_ task: URLSessionTask) {
        running.remove(task)
        waiting.removeAll { $0 === task }
        pump()
    }

    private static func pump() {
        while running.count < AppConstants.maxDownloadRequests && !waiting.isEmpty {
            let task = waiting.removeFirst()
            guard task.state == .suspended else { continue }
            running.insert(task)
            task.resume()
        }
    }

    static func session(_ delegate: URLSessionDataDelegate) -> URLSession {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.httpCookieStorage = nil
        cfg.httpShouldSetCookies = false
        cfg.httpCookieAcceptPolicy = .never
        cfg.urlCache = nil
        cfg.httpMaximumConnectionsPerHost = 8
        return URLSession(configuration: cfg, delegate: delegate, delegateQueue: queue)
    }

    static func request(_ url: URL) -> URLRequest {
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        req.setValue(AppConstants.userAgent, forHTTPHeaderField: "User-Agent")
        req.setValue(AppConstants.acceptHeaderValue, forHTTPHeaderField: "Accept")
        req.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        return req
    }
}

/// Cancel at headers even when the server ignores Range. No .part or download progress is created.
final class SizeProbe: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let url: URL
    private let finish: (Int64?) -> Void
    private var head = true
    private var size: Int64?

    init(url: URL, finish: @escaping (Int64?) -> Void) {
        self.url = url
        self.finish = finish
    }

    func start() {
        MediaRequests.queue.addOperation { self.send(MediaRequests.session(self)) }
    }

    private func send(_ session: URLSession) {
        var req = MediaRequests.request(url)
        req.timeoutInterval = 6
        if head { req.httpMethod = "HEAD" }
        else { req.setValue("bytes=0-0", forHTTPHeaderField: "Range") }
        MediaRequests.enqueue(session.dataTask(with: req))
    }

    static func length(_ http: HTTPURLResponse) -> Int64? {
        guard http.mimeType != "text/html" else { return nil }
        if http.statusCode == 206,
           let range = RangeSupport.parseContentRange(http.value(forHTTPHeaderField: "Content-Range")),
           range.start == 0, let total = range.total, total > range.end { return total }
        if http.statusCode == 200, let length = http.value(forHTTPHeaderField: "Content-Length").flatMap(Int64.init),
           length > 0 { return length }
        return nil
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        size = (response as? HTTPURLResponse).flatMap(Self.length)
        completionHandler(.cancel)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        MediaRequests.complete(task)
        if head && size == nil {
            head = false
            send(session)
        } else {
            session.finishTasksAndInvalidate()
            finish(size)
        }
    }
}

final class TransferWorker: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    enum WorkerOutcome {
        case finished, cancelledByPause, needUrlRefresh, needImageFallback, rangeMismatch
        case httpError(status: Int)
        case transientError(String)
    }

    struct ProgressEvent {
        var downloadedBytes: Int64
        var totalBytes: Int64
        var speedBytesPerSec: Double
    }

    private final class Part {
        let start: Int64
        let end: Int64?
        var task: URLSessionDataTask
        var retried = false
        var expected: Int64 = 0
        var data = Data()
        var streaming = false
        var complete = false

        init(start: Int64, end: Int64?, task: URLSessionDataTask) {
            self.start = start
            self.end = end
            self.task = task
        }
    }

    private let taskId: String
    private let partURL: URL
    private let remoteURL: URL
    private let canFallback: Bool
    private let threads: Int
    private let forceFull: Bool
    private let onProgress: (ProgressEvent) -> Void
    private let onFinish: (WorkerOutcome) -> Void

    // Confined to MediaRequests.queue, including explicit cancellation.
    private var session: URLSession?
    private var window = [Part]()
    private var file: FileHandle?
    private var finished = false
    private var total: Int64 = -1
    private var offset: Int64
    private var next: Int64
    private var validator: String?
    private var lastEmit: TimeInterval = 0
    private var lastFlush: TimeInterval = 0
    private var sampleTime = Date().timeIntervalSince1970
    private var sampleBytes: Int64
    private var speed: Double = 0

    init(taskId: String, remoteUrl: String, imageFallbackUrls: [String], startTier: Int,
         initialLocalBytes: Int64, forceFull: Bool, threads: Int,
         onProgress: @escaping (ProgressEvent) -> Void, onFinish: @escaping (WorkerOutcome) -> Void) {
        self.taskId = taskId
        partURL = DownloadDB.partialFileURL(taskId: taskId)
        remoteURL = URL(string: remoteUrl) ?? URL(string: "https://video.twimg.com/invalid")!
        canFallback = startTier + 1 < imageFallbackUrls.count
        self.threads = threads
        self.forceFull = forceFull
        offset = initialLocalBytes
        next = initialLocalBytes
        sampleBytes = initialLocalBytes
        self.onProgress = onProgress
        self.onFinish = onFinish
    }

    func start() {
        MediaRequests.queue.addOperation {
            guard !self.finished else { return }
            self.session = MediaRequests.session(self)
            let full = self.forceFull || (self.threads == 1 && self.offset == 0)
            self.issue(end: full ? nil : self.offset + Int64(AppConstants.downloadChunkSizeBytes) - 1)
        }
    }

    func requestCancel() {
        MediaRequests.queue.addOperation { self.finish(.cancelledByPause) }
    }

    private func issue(end: Int64?) {
        guard let session else { return }
        var request = MediaRequests.request(remoteURL)
        if let end {
            request.setValue("bytes=\(next)-\(end)", forHTTPHeaderField: "Range")
            request.setValue(validator, forHTTPHeaderField: "If-Range")
        }
        let task = session.dataTask(with: request)
        window.append(Part(start: next, end: end, task: task))
        if let end { next = end + 1 }
        MediaRequests.enqueue(task)
    }

    private func finish(_ outcome: WorkerOutcome) {
        guard !finished else { return }
        finished = true
        window.removeAll()
        session?.invalidateAndCancel()
        session = nil
        try? file?.close()
        file = nil
        let actual = DownloadDB.shared.partialBytes(taskId: taskId)
        if total > 0 || actual > 0 {
            DownloadDB.shared.updateProgress(id: taskId, downloadedBytes: actual, totalBytes: total)
        }
        if case .finished = outcome, actual <= 0 || actual != total {
            onFinish(.transientError("文件长度不匹配，请重试"))
        } else {
            onFinish(outcome)
        }
    }

    private func openFile(truncate: Bool) throws {
        if file != nil { return }
        if !FileManager.default.fileExists(atPath: partURL.path) {
            FileManager.default.createFile(atPath: partURL.path, contents: nil)
        }
        let handle = try FileHandle(forWritingTo: partURL)
        file = handle
        if truncate {
            try handle.truncate(atOffset: 0)
            offset = 0
            sampleBytes = 0
        }
        guard try handle.seekToEnd() == UInt64(offset) else { throw CocoaError(.fileWriteUnknown) }
        var url = partURL
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
        report(force: true)
    }

    private func report(force: Bool = false) {
        let now = Date().timeIntervalSince1970
        if now - sampleTime >= 0.8 {
            speed = Double(offset - sampleBytes) / (now - sampleTime)
            sampleTime = now
            sampleBytes = offset
        }
        if force || now - lastEmit >= Double(AppConstants.progressUiThrottleMs) / 1000 {
            lastEmit = now
            onProgress(ProgressEvent(downloadedBytes: offset, totalBytes: total, speedBytesPerSec: speed))
        }
        if force || now - lastFlush >= Double(AppConstants.progressDbFlushMs) / 1000 {
            lastFlush = now
            DownloadDB.shared.updateProgress(id: taskId, downloadedBytes: offset, totalBytes: total)
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        guard !finished, let part = window.first(where: { $0.task === dataTask }),
              let http = response as? HTTPURLResponse else {
            completionHandler(.cancel)
            finish(.transientError("无效的媒体响应"))
            return
        }
        func reject(_ outcome: WorkerOutcome) {
            completionHandler(.cancel)
            finish(outcome)
        }
        let status = http.statusCode
        let range = http.value(forHTTPHeaderField: "Content-Range")
        let length = http.value(forHTTPHeaderField: "Content-Length").flatMap(Int64.init)
        if (status == 403 || status == 404) && canFallback { return reject(.needImageFallback) }
        if status == 403 { return reject(.needUrlRefresh) }
        if status == 416, total < 0, offset > 0, range == "bytes */\(offset)" {
            total = offset
            return reject(.finished)
        }
        if status == 416 || status == 400 && part.end != nil { return reject(.rangeMismatch) }
        if status != 200 && status != 206 { return reject(.httpError(status: status)) }
        guard http.mimeType != "text/html" else { return reject(.transientError("未返回媒体文件")) }
        do {
            if status == 200 {
                // Only the initial request may take the single-stream fallback.
                guard file == nil else { return reject(.rangeMismatch) }
                total = length ?? -1
                part.streaming = true
                try openFile(truncate: true)
            } else {
                guard let end = part.end, let cr = RangeSupport.parseContentRange(range),
                      cr.start == part.start, cr.end >= cr.start, cr.end <= end,
                      total <= 0 || cr.total == total else { return reject(.rangeMismatch) }
                if let size = cr.total {
                    guard size > cr.end, cr.end == min(end, size - 1) else { return reject(.rangeMismatch) }
                    total = size
                }
                if let etag = http.value(forHTTPHeaderField: "ETag"), !etag.hasPrefix("W/") {
                    if let validator, validator != etag { return reject(.rangeMismatch) }
                    validator = etag
                }
                part.expected = cr.end - cr.start + 1
                guard length == nil || length == part.expected else { return reject(.rangeMismatch) }
                try openFile(truncate: false)
            }
            completionHandler(.allow)
        } catch {
            reject(.transientError("无法打开临时文件"))
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard !finished, let part = window.first(where: { $0.task === dataTask }) else { return }
        if part.streaming {
            do {
                try file?.write(contentsOf: data)
                offset += Int64(data.count)
                report()
            } catch { finish(.transientError("写盘失败")) }
        } else if part.data.count + data.count <= part.expected {
            part.data.append(data)
        } else {
            finish(.rangeMismatch)
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        MediaRequests.complete(task)
        guard !finished, let part = window.first(where: { $0.task === task }) else { return }
        if let error {
            if !part.streaming, part.end != nil, !part.retried, let request = task.originalRequest {
                part.retried = true
                part.data.removeAll()
                part.task = session.dataTask(with: request)
                MediaRequests.enqueue(part.task)
                return
            }
            return finish(.transientError(error.localizedDescription))
        }
        if part.streaming {
            if total < 0 { total = offset }
            return finish(.finished)
        }
        guard part.expected > 0, part.data.count == part.expected else {
            return finish(.transientError("分片提前中断"))
        }
        part.complete = true
        // Later ranges can finish first. Never create a hole in the resumable prefix.
        do {
            while let first = window.first, first.complete {
                guard first.start == offset else { return finish(.rangeMismatch) }
                try file?.write(contentsOf: first.data)
                offset += first.expected
                window.removeFirst()
                report()
            }
        } catch { return finish(.transientError("写盘失败")) }
        if offset == total { return finish(.finished) }
        if window.isEmpty { next = offset }
        let limit = RangeSupport.width(threads, total: total)
        while window.count < limit && (total < 0 || next < total) {
            let end = next + 1024 * 1024 - 1
            issue(end: total > 0 ? min(total - 1, end) : end)
        }
    }
}
