import SwiftUI
import Photos

struct SettingsView: View {
    @ObservedObject private var settingsStore = SettingsStore.shared
    @ObservedObject private var sessionManager = SessionManager.shared
    @ObservedObject private var router = RouterCoordinator.shared

    @State private var snapshotBytes: Int64 = 0
    @State private var partialBytes: Int64 = 0
    @State private var engineChecking = false
    @State private var engineCheckResult: ParseSelfCheckResult?
    @State private var versionTapCount = 0
    @State private var lastVersionTapTime: TimeInterval = 0
    @State private var devUnlockedInSession = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("设置")
                    .font(.system(size: 22, weight: .bold))
                Spacer()
            }
            .padding(.horizontal, 16)
            .frame(height: 54)
            .background(Color(.systemBackground))

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    // Signing warning card (within 3 days)
                    if let warn = router.signingWarningMessage, SigningInspector.expirationDate() != nil {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 6) {
                                Image(systemName: "exclamationmark.triangle.fill").foregroundColor(.orange)
                                Text("侧载签名即将到期").font(.system(size: 14, weight: .semibold))
                            }
                            Text("请用相同 Bundle ID 覆盖重签，切勿先卸载 App（卸载会清空下载记录与未导出任务）")
                                .font(.system(size: 12)).foregroundColor(.primary)
                            Button("查看续签说明") { router.pushSettingsSub("renew") }
                                .font(.system(size: 12, weight: .semibold)).foregroundColor(.blue)
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.yellow.opacity(0.22))
                        .cornerRadius(12)
                        .padding(.horizontal, 14)
                        .padding(.top, 10)
                    }

                    // Group 1: 消息与账号 (items 1..3)
                    settingsGroup(title: "消息与账号") {
                        // 1. X 通知 (fixed first item)
                        rowButton(action: { router.openNotificationsEntry() }) {
                            HStack {
                                Label("X 通知", systemImage: "bell")
                                    .font(.system(size: 16))
                                Spacer()
                                Image(systemName: "chevron.right").font(.system(size: 13)).foregroundColor(.secondary)
                            }
                            .padding(.vertical, 4)
                        }
                        rowDivider

                        // 2. 当前账号
                        HStack {
                            Label("当前账号", systemImage: "person.circle")
                                .font(.system(size: 16))
                            Spacer()
                            if sessionManager.isLoggedIn {
                                VStack(alignment: .trailing, spacing: 2) {
                                    Text(sessionManager.screenName ?? "已登录").font(.system(size: 14, weight: .medium))
                                    if let uid = sessionManager.currentUserId {
                                        Text("UID \(uid)").font(.system(size: 10)).foregroundColor(.secondary)
                                    }
                                }
                            } else {
                                Text("未登录").font(.system(size: 14)).foregroundColor(.secondary)
                                Button("去登录") { router.requestLogin(target: .homeTimeline) }
                                    .font(.system(size: 13, weight: .semibold))
                            }
                        }
                        .padding(.vertical, 4)
                        rowDivider

                        // 3. 退出登录 / 切换账号
                        HStack {
                            Label(sessionManager.isLoggedIn ? "退出登录 / 切换账号" : "登录 X 账号", systemImage: "arrow.left.arrow.right.circle")
                                .font(.system(size: 16))
                                .foregroundColor(sessionManager.isLoggedIn ? .red : .primary)
                            Spacer()
                            if sessionManager.isLoggedIn {
                                Button("切换") { router.requestLogoutConfirm(switchAccount: true) }
                                    .font(.system(size: 13)).padding(.horizontal, 8).padding(.vertical, 4)
                                    .background(Color(.systemGray6)).cornerRadius(6)
                                Button("退出") { router.requestLogoutConfirm(switchAccount: false) }
                                    .font(.system(size: 13)).foregroundColor(.red).padding(.horizontal, 8).padding(.vertical, 4)
                                    .background(Color.red.opacity(0.1)).cornerRadius(6)
                            } else {
                                Image(systemName: "chevron.right").font(.system(size: 13)).foregroundColor(.secondary)
                            }
                        }
                        .padding(.vertical, 4)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            if sessionManager.isLoggedIn { router.requestLogoutConfirm(switchAccount: true) }
                            else { router.requestLogin(target: .homeTimeline) }
                        }
                    }

                    // Group 2: 下载设置
                    settingsGroup(title: "下载设置") {
                        VStack(alignment: .leading, spacing: 6) {
                            Toggle(isOn: Binding(
                                get: { settingsStore.settings.autoDownload },
                                set: { settingsStore.setAutoDownload($0) } // D6: setter never touches existing tasks
                            )) {
                                Label("是否立即下载", systemImage: "arrow.down.circle")
                                    .font(.system(size: 16))
                            }
                            Text("仅影响新加入的任务。关闭时，新任务以暂停状态入队，不自动下载，避免占用浏览网速；需要时在下载页手动开始。")
                                .font(.system(size: 11)).foregroundColor(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(.vertical, 4)
                        rowDivider

                        rowButton(action: { router.pushSettingsSub("quality") }) {
                            chevronRow(icon: "slider.horizontal.3", title: "默认下载清晰度", value: qualityLabel(settingsStore.settings.defaultQuality))
                        }
                        rowDivider

                        rowButton(action: { router.pushSettingsSub("concurrency") }) {
                            chevronRow(icon: "square.stack.3d.up", title: "同时下载任务数", value: "\(settingsStore.settings.maxConcurrentDownloads)")
                        }
                        rowDivider

                        rowButton(action: { router.pushSettingsSub("threads") }) {
                            chevronRow(icon: "arrow.down.to.line", title: "单任务下载线程数", value: settingsStore.settings.threadLabel)
                        }
                        rowDivider

                        VStack(alignment: .leading, spacing: 4) {
                            Toggle(isOn: Binding(
                                get: { settingsStore.settings.wifiOnly },
                                set: { settingsStore.setWifiOnly($0) }
                            )) {
                                Label("仅 Wi-Fi 下载", systemImage: "wifi")
                                    .font(.system(size: 16))
                            }
                            Text("开启后使用移动数据时暂停自动下载，Wi-Fi 恢复后自动继续")
                                .font(.system(size: 11)).foregroundColor(.secondary)
                        }
                        .padding(.vertical, 4)
                        rowDivider

                        // 8. 保存位置
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Label("保存位置", systemImage: "photo.on.rectangle.angled")
                                    .font(.system(size: 16))
                                Spacer()
                            }
                            Text("照片 App → 相簿 → x download")
                                .font(.system(size: 13, weight: .medium)).foregroundColor(.secondary)
                            Text("图片和视频均保存到该自建相簿（小写 x）")
                                .font(.system(size: 11)).foregroundColor(.secondary.opacity(0.85))
                            HStack(spacing: 10) {
                                Button("检查相册权限") { checkPhotoPermission() }
                                    .font(.system(size: 12, weight: .medium))
                                    .padding(.horizontal, 10).padding(.vertical, 6)
                                    .background(Color.blue.opacity(0.12)).cornerRadius(7)
                                Button("打开系统设置") { StorageExporter.shared.openSystemSettings() }
                                    .font(.system(size: 12)).foregroundColor(.blue)
                            }
                        }
                        .padding(.vertical, 4)
                    }

                    // Group 3: 存储与缓存 (items 9..10)
                    settingsGroup(title: "存储与缓存") {
                        rowButton(action: { router.pushSettingsSub("storageDetail") }) {
                            VStack(alignment: .leading, spacing: 4) {
                                chevronRow(icon: "internaldrive", title: "存储占用明细", value: "")
                                Text("浏览快照缓存 \(mbString(snapshotBytes)) · 下载临时文件 \(mbString(partialBytes))")
                                    .font(.system(size: 12)).foregroundColor(.secondary)
                            }
                        }
                        rowDivider

                        rowButton(action: {
                            router.requestClearSnapshotsConfirm { refreshStorageUsage() }
                        }) {
                            HStack {
                                Label("清理浏览快照", systemImage: "trash")
                                    .font(.system(size: 16)).foregroundColor(.red)
                                Spacer()
                            }
                            .padding(.vertical, 4)
                        }
                    }

                    // Group 4: 服务与关于 (items 11..15)
                    settingsGroup(title: "服务与关于") {
                        // 11. 内置解析引擎状态自检 (NEW architecture: NO backend domain / NO API Key)
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Label("内置解析引擎自检", systemImage: "cpu")
                                    .font(.system(size: 16))
                                Spacer()
                                if engineChecking {
                                    ProgressView().scaleEffect(0.8)
                                } else {
                                    Button("检测") { runEngineSelfCheck() }
                                        .font(.system(size: 13, weight: .medium))
                                        .padding(.horizontal, 12).padding(.vertical, 6)
                                        .background(Color.blue.opacity(0.12)).cornerRadius(8)
                                }
                            }
                            Text("解析模块内置于 App 进程内运行，直接连接上游公开解析站与 CDN，无自建后台服务")
                                .font(.system(size: 11)).foregroundColor(.secondary)
                            if let res = engineCheckResult {
                                Text((res.ok ? "✓ " : "⚠️ ") + res.message)
                                    .font(.system(size: 12))
                                    .foregroundColor(res.ok ? .green : .orange)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .padding(.vertical, 4)
                        rowDivider

                        // 12. 开源许可证
                        rowButton(action: { router.pushSettingsSub("licenses") }) {
                            chevronRow(icon: "doc.text", title: "开源许可证", value: "")
                        }
                        rowDivider

                        // 13. 使用与版权说明 / 隐私说明
                        rowButton(action: { router.pushSettingsSub("legal") }) {
                            chevronRow(icon: "hand.raised", title: "使用与版权说明 / 隐私说明", value: "")
                        }
                        rowDivider

                        // 14. 版本号与开发者设置 (5 taps unlocks developer settings — stats / cache / fault simulation only)
                        rowButton(action: { handleVersionTap() }) {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Label("版本号与开发者设置", systemImage: "info.circle")
                                        .font(.system(size: 16))
                                    Spacer()
                                    Text("\(appVersion)（\(buildNumber)）").font(.system(size: 13)).foregroundColor(.secondary)
                                        .lineLimit(1).minimumScaleFactor(0.8)
                                    if devUnlockedInSession {
                                        Image(systemName: "chevron.right").font(.system(size: 13)).foregroundColor(.secondary)
                                    }
                                }
                                Text(devUnlockedInSession ? "点击可再次进入开发者设置" : "连续点击版本号 5 次开启开发者设置")
                                    .font(.system(size: 11)).foregroundColor(.secondary.opacity(0.8))
                            }
                            .padding(.vertical, 4)
                        }

                        // 15. 侧载签名有效期 (only shown when mobileprovision expiration exists)
                        if let expStr = SigningInspector.formattedExpiration(), let exp = SigningInspector.expirationDate() {
                            rowDivider
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Label("侧载签名有效期", systemImage: "calendar.badge.clock")
                                        .font(.system(size: 16))
                                    Spacer()
                                    Text("至 \(expStr)").font(.system(size: 13)).foregroundColor(.secondary)
                                }
                                if SigningInspector.shouldWarn(expiration: exp) {
                                    Text("请用相同 Bundle ID 覆盖重签，切勿先卸载 App（卸载会清空下载记录与未导出任务）")
                                        .font(.system(size: 11)).foregroundColor(.orange).fixedSize(horizontal: false, vertical: true)
                                }
                                HStack(spacing: 12) {
                                    Button("查看续签说明") { router.pushSettingsSub("renew") }.font(.system(size: 12, weight: .medium))
                                    Button("开启到期本地提醒") {
                                        LocalNotifier.shared.requestAuthorizationIfNeeded()
                                        LocalNotifier.shared.scheduleSigningReminders(expiration: exp)
                                        router.showToast("已预约到期前 3 天和 1 天的本地提醒（需系统通知授权）")
                                    }.font(.system(size: 12)).foregroundColor(.blue)
                                }
                            }
                            .padding(.vertical, 4)
                        }
                    }
                }
                .padding(.vertical, 8)
            }
        }
        .background(Color(.systemGroupedBackground))
        .onAppear { refreshStorageUsage() }
    }

    private var appVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0.0"
    }

    private var buildNumber: String {
        Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
    }

    private func qualityLabel(_ q: String) -> String {
        switch q {
        case "1080p": return "1080p"
        case "720p": return "720p"
        case "480p": return "480p"
        default: return "最高清晰度"
        }
    }

    private func mbString(_ bytes: Int64) -> String {
        String(format: "%.1f MB", Double(bytes) / 1024.0 / 1024.0)
    }

    private func refreshStorageUsage() {
        snapshotBytes = SnapshotStore.shared.storageBytes()
        partialBytes = DownloadDB.partialStorageBytes()
    }

    private func handleVersionTap() {
        let now = Date().timeIntervalSince1970
        if now - lastVersionTapTime > 2.4 { versionTapCount = 0 }
        lastVersionTapTime = now
        versionTapCount += 1
        if devUnlockedInSession || versionTapCount >= 5 {
            versionTapCount = 0
            devUnlockedInSession = true
            router.pushSettingsSub("developer")
        }
    }

    private func checkPhotoPermission() {
        let status = StorageExporter.shared.authorizationStatus()
        let label: String
        switch status {
        case .authorized: label = "已授权完全访问（可正常写入 x download 相簿）"
        case .limited: label = "受限访问（为保证相簿写入请改为完全访问）"
        case .denied: label = "已拒绝"
        case .restricted: label = "受系统限制"
        case .notDetermined: label = "尚未请求授权（首次导出时会请求）"
        @unknown default: label = "未知状态"
        }
        router.activeConfirm = ConfirmRequest(
            title: "相册权限状态",
            message: label + "\n如需调整，可点击下方「去系统设置」打开本 App 权限页。",
            confirmTitle: "去系统设置",
            onConfirm: { _ in StorageExporter.shared.openSystemSettings() }
        )
    }

    private func runEngineSelfCheck() {
        guard !engineChecking else { return }
        engineChecking = true
        Task {
            let res = await ParseEngine.shared.selfCheck()
            await MainActor.run {
                engineCheckResult = res
                engineChecking = false
            }
        }
    }

    @ViewBuilder
    private func settingsGroup<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(.secondary)
                .padding(.horizontal, 22)
            VStack(spacing: 8) { content() }
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .background(Color(.systemBackground))
                .cornerRadius(14)
                .padding(.horizontal, 14)
        }
    }

    private var rowDivider: some View {
        Divider().padding(.leading, 38)
    }

    private func rowButton<Content: View>(action: @escaping () -> Void, @ViewBuilder content: () -> Content) -> some View {
        Button(action: action) {
            content().foregroundColor(.primary)
        }
        .buttonStyle(.plain)
    }

    private func chevronRow(icon: String, title: String, value: String) -> some View {
        HStack {
            Label(title, systemImage: icon).font(.system(size: 16))
            Spacer()
            if !value.isEmpty {
                Text(value).font(.system(size: 14)).foregroundColor(.secondary)
            }
            Image(systemName: "chevron.right").font(.system(size: 13)).foregroundColor(.secondary)
        }
        .padding(.vertical, 4)
    }
}
