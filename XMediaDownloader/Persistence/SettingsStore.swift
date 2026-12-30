import Foundation
import Combine

/// AppSettings persisted in UserDefaults. `autoDownload` setter NEVER touches existing tasks (D6).
@MainActor
public final class SettingsStore: ObservableObject {
    public static let shared = SettingsStore()

    private let defaults = UserDefaults.standard
    private let key = "xdl_app_settings_v1"

    @Published public private(set) var settings: AppSettings {
        didSet { persist() }
    }

    /// Publish hooks subscribed by DownloadScheduler for non-autoDownload side effects (wifiOnly / maxConcurrent).
    public let settingsSubject = PassthroughSubject<AppSettings, Never>()

    private init() {
        if let data = defaults.data(forKey: key),
           let decoded = try? JSONDecoder().decode(AppSettings.self, from: data) {
            var restored = decoded
            restored.maxConcurrentDownloads = max(1, min(5, decoded.maxConcurrentDownloads))
            self.settings = restored
        } else {
            self.settings = AppSettings()
        }
        // Ensure developer simulate flag defaults false
        defaults.register(defaults: ["dev_simulate_upstream_failure": false])
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(settings) {
            defaults.set(data, forKey: key)
        }
        defaults.set(settings.devSimulateUpstreamFailure, forKey: "dev_simulate_upstream_failure")
        settingsSubject.send(settings)
    }

    /// D6 red line: toggling autoDownload only saves the flag. Existing tasks' statuses are NEVER modified.
    public func setAutoDownload(_ on: Bool) {
        var copy = settings
        copy.autoDownload = on
        settings = copy
    }

    public func setDefaultQuality(_ q: String) {
        var copy = settings
        copy.defaultQuality = q
        settings = copy
    }

    public func setMaxConcurrent(_ n: Int) {
        var copy = settings
        copy.maxConcurrentDownloads = max(1, min(5, n))
        settings = copy
    }

    public func setThreadsPerDownload(_ n: Int) {
        guard AppConstants.threadsPerDownloadOptions.contains(n) else { return }
        settings.threadsPerDownload = n
    }

    public func setWifiOnly(_ on: Bool) {
        var copy = settings
        copy.wifiOnly = on
        settings = copy
    }

    public func setDownloadSegment(_ seg: String) {
        var copy = settings
        copy.downloadSeg = seg
        settings = copy
    }

    public func setDevSimulateFailure(_ on: Bool) {
        var copy = settings
        copy.devSimulateUpstreamFailure = on
        settings = copy
        defaults.set(on, forKey: "dev_simulate_upstream_failure")
    }

    public func setTheme(_ t: String) {
        var copy = settings
        copy.theme = t
        settings = copy
    }
}
