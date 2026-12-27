import Foundation
import UserNotifications

public final class DiagnosticsKit {
    public static let shared = DiagnosticsKit()

    private let queue = DispatchQueue(label: "xdl.diagnostics", qos: .utility)
    private var entries: [String] = []

    private var logFileURL: URL {
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first!
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("xdl_diagnostics.log")
    }

    private init() {
        loadFromDisk()
    }

    private func redact(_ text: String) -> String {
        var s = text
        let patterns: [(String, String)] = [
            ("(?i)(auth_token|ct0|csrftoken|authorization|cookie|password)([\"'\\s:=]+)([^\"'\\s,;]{4,})", "$1$2****"),
            ("(?i)(token|signature|sig|expires|key-pair-id)(=)([^&\\s]{4,})", "$1$2****"),
            ("(https://video\\.twimg\\.com/[^\\s?\"']+)\\?[^\\s\"']+", "$1?[query-redacted]")
        ]
        for (p, rep) in patterns {
            s = s.replacingOccurrences(of: p, with: rep, options: .regularExpression)
        }
        if s.count > AppConstants.diagnosticSingleMessageMaxChars {
            s = String(s.prefix(AppConstants.diagnosticSingleMessageMaxChars)) + "…"
        }
        return s
    }

    private func loadFromDisk() {
        if let txt = try? String(contentsOf: logFileURL, encoding: .utf8) {
            entries = txt.split(separator: "\n").map(String.init).suffix(AppConstants.diagnosticLogRingSize).map { $0 }
        }
    }

    public func log(_ category: String, _ message: String) {
        queue.async {
            let f = DateFormatter()
            f.dateFormat = "yyyy-MM-dd HH:mm:ss"
            let line = "\(f.string(from: Date())) [\(category)] \(self.redact(message))"
            NSLog("[XDL][%@] %@", category, self.redact(message))
            self.entries.append(line)
            if self.entries.count > AppConstants.diagnosticLogRingSize {
                self.entries.removeFirst(self.entries.count - AppConstants.diagnosticLogRingSize)
            }
            let joined = self.entries.joined(separator: "\n")
            try? joined.data(using: .utf8)?.write(to: self.logFileURL, options: .atomic)
        }
    }

    public func recentEntries() -> [String] {
        queue.sync { entries }
    }

    public func exportFileURL() throws -> URL {
        let text = queue.sync { entries.joined(separator: "\n") }
        let dir = FileManager.default.temporaryDirectory
        let url = dir.appendingPathComponent("XDL-diagnostics-\(Int(Date().timeIntervalSince1970)).log")
        try text.data(using: .utf8)?.write(to: url)
        return url
    }
}

public final class LocalNotifier {
    public static let shared = LocalNotifier()
    private init() {}

    public func requestAuthorizationIfNeeded() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
    }

    public func notifyDownloadCompleted(fileName: String) {
        UNUserNotificationCenter.current().getNotificationSettings { settings in
            guard settings.authorizationStatus == .authorized else { return }
            let content = UNMutableNotificationContent()
            content.title = "下载完成 · 已保存"
            content.body = fileName
            content.userInfo = ["route": "downloadsCompleted"]
            content.sound = .default
            let req = UNNotificationRequest(identifier: "dl_\(UUID().uuidString)", content: content, trigger: nil)
            UNUserNotificationCenter.current().add(req)
        }
    }

    public func scheduleSigningReminders(expiration: Date) {
        let center = UNUserNotificationCenter.current()
        for id in AppConstants.signingReminderIdentifiers {
            center.removePendingNotificationRequests(withIdentifiers: [id])
        }
        center.getNotificationSettings { settings in
            guard settings.authorizationStatus == .authorized else { return }
            let cal = Calendar.current
            for (idx, daysAhead) in [(3, 0), (1, 1)] {
                let target = cal.date(byAdding: .day, value: -daysAhead, to: expiration) ?? expiration
                var comps = cal.dateComponents([.year, .month, .day], from: target)
                comps.hour = 10
                comps.minute = 0
                guard let fireDate = cal.date(from: comps), fireDate > Date() else { continue }
                let content = UNMutableNotificationContent()
                content.title = "XDL 侧载签名即将到期"
                content.body = "请在到期前用相同 Bundle ID 覆盖重签（切勿卸载，卸载会清空下载记录）"
                content.sound = .default
                let trigger = UNCalendarNotificationTrigger(dateMatching: cal.dateComponents([.year, .month, .day, .hour, .minute], from: fireDate), repeats: false)
                let req = UNNotificationRequest(identifier: AppConstants.signingReminderIdentifiers[idx], content: content, trigger: trigger)
                center.add(req)
            }
        }
    }
}

public enum SigningInspector {
    /// Parse embedded.mobileprovision CMS wrapper by locating embedded XML plist.
    public static func expirationDate() -> Date? {
        guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
              let data = try? Data(contentsOf: url) else { return nil }
        guard let startRange = data.range(of: Data("<?xml".utf8)),
              let endRange = data.range(of: Data("</plist>".utf8), options: .backwards) else { return nil }
        guard endRange.upperBound >= startRange.lowerBound else { return nil }
        let slice = data[startRange.lowerBound..<endRange.upperBound]
        guard let obj = try? PropertyListSerialization.propertyList(from: Data(slice), options: [], format: nil) as? [String: Any],
              let exp = obj["ExpirationDate"] as? Date else { return nil }
        return exp
    }

    public static func daysRemaining(from now: Date = Date()) -> Int? {
        guard let exp = expirationDate() else { return nil }
        return Calendar.current.dateComponents([.day], from: now, to: exp).day
    }

    public static func shouldWarn(expiration: Date, now: Date = Date()) -> Bool {
        let remaining = expiration.timeIntervalSince(now)
        return remaining > -86400 && remaining <= Double(AppConstants.signingWarnAheadDays) * 86400
    }

    public static func formattedExpiration() -> String? {
        guard let exp = expirationDate() else { return nil }
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: exp)
    }
}
