import SwiftUI
import UIKit

// MARK: - Pushed pages host (P-07 notifications / P-08 external / settings subpages)

struct PushPageHost: View {
    let page: PushPage
    @ObservedObject private var router = RouterCoordinator.shared
    @ObservedObject private var webManager = WebContainerManager.shared

    var body: some View {
        switch page {
        case .notifications:
            if let box = router.auxiliaryBoxes[page.id] {
                FullScreenWebScaffold(
                    title: "通知",
                    subtitle: box.isLoading ? "加载中…" : "X 官方通知页",
                    showDomainBadge: false,
                    onBack: { router.handleBack() },
                    onRefresh: { router.manualRefreshCurrent(source: .notifications, boxOverride: box) },
                    extraButtonTitle: nil,
                    extraButtonAction: nil,
                    box: box
                )
            } else {
                Color.clear
            }

        case .external(let urlString):
            if let box = router.auxiliaryBoxes[page.id] {
                FullScreenWebScaffold(
                    title: box.displayTitle,
                    subtitle: box.domainBadge ?? urlString,
                    showDomainBadge: true,
                    onBack: { router.popTopPushPage() },
                    onRefresh: { box.webView.reload() },
                    extraButtonTitle: "浏览器打开",
                    extraButtonAction: { box.openInSystemBrowser() },
                    box: box,
                    readOnlyNotice: "内置只读页 · 未注入下载桥与脚本（外链安全隔离）"
                )
            } else {
                Color.clear
            }

        case .settingsSub(let key):
            SettingsSubPageView(subKey: key)
        }
    }
}

struct FullScreenWebScaffold: View {
    let title: String
    let subtitle: String
    let showDomainBadge: Bool
    let onBack: () -> Void
    let onRefresh: () -> Void
    let extraButtonTitle: String?
    let extraButtonAction: (() -> Void)?
    let box: WebBox
    var readOnlyNotice: String? = nil

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Button(action: onBack) {
                    HStack(spacing: 2) {
                        Image(systemName: "chevron.left").font(.system(size: 17, weight: .semibold))
                        Text("返回").font(.system(size: 15))
                    }
                    .frame(minHeight: 40)
                }
                VStack(spacing: 1) {
                    Text(title).font(.system(size: 17, weight: .semibold)).lineLimit(1)
                    Text(subtitle).font(.system(size: 10)).foregroundColor(.secondary).lineLimit(1)
                }
                .frame(maxWidth: .infinity)

                Button(action: onRefresh) {
                    Image(systemName: "arrow.clockwise").font(.system(size: 16))
                        .frame(width: 36, height: 40)
                }
                .foregroundColor(.blue)

                if let extraTitle = extraButtonTitle, let action = extraButtonAction {
                    Button(extraTitle, action: action)
                        .font(.system(size: 12, weight: .medium))
                        .lineLimit(1)
                        .fixedSize()
                }
            }
            .padding(.horizontal, 10)
            .frame(minHeight: 54)
            .background(Color(.systemBackground))

            if let notice = readOnlyNotice {
                Text(notice)
                    .font(.system(size: 11)).foregroundColor(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 14).padding(.vertical, 5)
                    .background(Color(.systemGray6))
            }
            Divider()
            WebBoxView(box: box)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Color(.systemBackground).ignoresSafeArea())
    }
}

struct LoginOverlayView: View {
    let login: LoginPresentation
    @ObservedObject private var router = RouterCoordinator.shared

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button("取消") {
                    router.cancelLogin()
                }
                .font(.system(size: 16))
                .frame(minHeight: 40)
                Spacer()
                VStack(spacing: 2) {
                    Text("登录 X 账号").font(.system(size: 17, weight: .semibold))
                    Text("X 官方网页 · 原生不读取密码").font(.system(size: 10)).foregroundColor(.secondary)
                }
                Spacer()
                // Placeholder to balance HStack
                Color.clear.frame(width: 44, height: 40)
            }
            .padding(.horizontal, 14)
            .frame(height: 54)
            .background(Color(.systemBackground))
            Divider()

            WebBoxView(box: login.box)
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            HStack(spacing: 6) {
                Image(systemName: "lock.shield").font(.system(size: 12)).foregroundColor(.blue)
                Text("密码、验证码与两步验证均在 x.com 官方网页完成；Cookie 加密备份在本机 Keychain。")
                    .font(.system(size: 11)).foregroundColor(.secondary)
            }
            .padding(10)
            .background(Color(.systemGroupedBackground))
        }
        .background(Color(.systemBackground).ignoresSafeArea())
        .gesture(
            DragGesture().onEnded { value in
                if value.startLocation.x < 30 && value.translation.width > 60 { router.handleBack() }
            }
        )
    }
}

// MARK: - M-01 Media Selection Bottom Sheet

struct MediaPickerSheetView: View {
    @Binding var draftBinding: MediaPickerDraft
    @ObservedObject private var router = RouterCoordinator.shared
    @ObservedObject private var settingsStore = SettingsStore.shared

    private var draft: MediaPickerDraft { draftBinding }
    private var selectableItems: [UnifiedMediaItem] { draft.items.filter { $0.isSelectable } }
    private var allSelectableChecked: Bool {
        !selectableItems.isEmpty && selectableItems.allSatisfy { draft.checkedIds.contains($0.id) }
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            Color.black.opacity(0.38)
                .ignoresSafeArea()
                .onTapGesture { router.mediaPickerDraft = nil }

            VStack(spacing: 0) {
                Capsule()
                    .fill(Color(.systemGray4))
                    .frame(width: 36, height: 5)
                    .padding(.top, 8)
                    .padding(.bottom, 6)

                // Header
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("选择要下载的文件").font(.system(size: 17, weight: .semibold))
                        Text("已选 \(draft.checkedIds.count) / 共 \(selectableItems.count) 项")
                            .font(.system(size: 12)).foregroundColor(.secondary)
                    }
                    Spacer()
                    Button(allSelectableChecked ? "全不选" : "全选") {
                        toggleSelectAll()
                    }
                    .font(.system(size: 14, weight: .medium))
                    .disabled(selectableItems.isEmpty)
                    Button(action: { router.mediaPickerDraft = nil }) {
                        Image(systemName: "xmark.circle.fill").font(.system(size: 20)).foregroundColor(.secondary)
                    }
                    .padding(.leading, 6)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)

                if draft.items.contains(where: { !$0.buildState.isReady }) {
                    Text("部分视频解析失败不影响其他图片下载；可点击失败卡片上的「重试」单独重新解析。")
                        .font(.system(size: 11)).foregroundColor(.orange)
                        .padding(.horizontal, 16).padding(.bottom, 6)
                }

                ScrollView {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                        ForEach(draft.items) { item in
                            MediaPickerCardView(
                                item: item,
                                isChecked: draft.checkedIds.contains(item.id),
                                onToggle: { toggleItem(item) },
                                onRetry: { router.retryFailedPickerItem(itemId: item.id) }
                            )
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 12)
                }
                .frame(maxHeight: UIScreen.main.bounds.height * 0.56)

                Divider()
                HStack(spacing: 12) {
                    Button("取消") {
                        router.mediaPickerDraft = nil // Discard draft — zero tasks created
                    }
                    .font(.system(size: 15, weight: .medium))
                    .foregroundColor(.primary)
                    .frame(width: 92)
                    .padding(.vertical, 12)
                    .background(Color(.systemGray6))
                    .cornerRadius(12)

                    Button(action: {
                        router.confirmMediaPicker(draft.checkedIds)
                    }) {
                        Text(settingsStore.settings.autoDownload ? "立即下载（\(draft.checkedIds.count)）" : "加入下载队列（\(draft.checkedIds.count)）")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundColor(draft.checkedIds.isEmpty ? Color.gray : .white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .background(draft.checkedIds.isEmpty ? Color(.systemGray5) : Color.blue)
                            .cornerRadius(12)
                    }
                    .disabled(draft.checkedIds.isEmpty)
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 14)
                .background(Color(.systemBackground))
            }
            .background(Color(.systemBackground))
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
    }

    private func toggleItem(_ item: UnifiedMediaItem) {
        guard item.isSelectable else { return }
        var d = draft
        if d.checkedIds.contains(item.id) { d.checkedIds.remove(item.id) }
        else { d.checkedIds.insert(item.id) }
        draftBinding = d
    }

    private func toggleSelectAll() {
        var d = draft
        if allSelectableChecked {
            d.checkedIds.subtract(selectableItems.map { $0.id })
        } else {
            d.checkedIds.formUnion(selectableItems.map { $0.id })
        }
        draftBinding = d
    }
}

struct MediaPickerCardView: View {
    let item: UnifiedMediaItem
    let isChecked: Bool
    let onToggle: () -> Void
    let onRetry: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .topLeading) {
                ZStack {
                    Color(.systemGray5)
                    if let urlStr = item.thumbRemoteUrl, !urlStr.isEmpty, let url = URL(string: urlStr) {
                        AsyncImage(url: url) { phase in
                            switch phase {
                            case .success(let img): img.resizable().scaledToFill()
                            default:
                                Image(systemName: item.kind.isVideoLike ? "film" : "photo").foregroundColor(.gray)
                            }
                        }
                    } else {
                        Image(systemName: item.kind.isVideoLike ? "film" : "photo").font(.title2).foregroundColor(.gray)
                    }
                }
                .aspectRatio(1, contentMode: .fit)
                .frame(maxWidth: .infinity)
                .frame(height: (UIScreen.main.bounds.width - 42) / 2)
                .clipped()

                // Type badge (top-left)
                Text(badgeText)
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 5).padding(.vertical, 2)
                    .background(Color.black.opacity(0.65))
                    .cornerRadius(4)
                    .padding(6)

                // Selection circle or status (top-right)
                HStack {
                    Spacer()
                    if item.inActiveQueue {
                        Text("队列中").font(.system(size: 9, weight: .semibold)).foregroundColor(.white)
                            .padding(.horizontal, 5).padding(.vertical, 2).background(Color.orange).cornerRadius(4).padding(6)
                    } else if case .ready = item.buildState {
                        Image(systemName: isChecked ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 22, weight: .semibold))
                            .foregroundColor(isChecked ? .blue : Color.white.opacity(0.9))
                            .shadow(color: .black.opacity(0.25), radius: 1)
                            .padding(6)
                    }
                }

                if item.downloadedBefore {
                    VStack {
                        Spacer()
                        HStack {
                            Spacer()
                            Text("已下载过")
                                .font(.system(size: 9, weight: .medium)).foregroundColor(.white)
                                .padding(.horizontal, 5).padding(.vertical, 2)
                                .background(Color.gray.opacity(0.85)).cornerRadius(4)
                                .padding(6)
                        }
                    }
                }

                // Failed overlay
                if case .failed(let msg) = item.buildState {
                    VStack(spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 22)).foregroundColor(.orange)
                        Text("视频解析失败").font(.system(size: 12, weight: .semibold)).foregroundColor(.primary)
                        Text(msg).font(.system(size: 9)).foregroundColor(.secondary).lineLimit(2).multilineTextAlignment(.center).padding(.horizontal, 6)
                        Button("重试", action: onRetry)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 14).padding(.vertical, 5)
                            .background(Color.blue).cornerRadius(10)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color(.systemBackground).opacity(0.94))
                }
            }
            .frame(height: (UIScreen.main.bounds.width - 42) / 2)
            .clipShape(RoundedRectangle(cornerRadius: 12))

            HStack {
                Text(item.qualityLabel)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(item.isSelectable ? .primary : .secondary)
                Spacer()
            }
        }
        .padding(6)
        .background(Color(.systemGray6).opacity(0.55))
        .cornerRadius(14)
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .stroke(isChecked ? Color.blue : Color.clear, lineWidth: 2)
        )
        .opacity(item.inActiveQueue ? 0.78 : 1.0)
        .contentShape(Rectangle())
        .onTapGesture { onToggle() }
    }

    private var badgeText: String {
        item.sourceKind == .quoted ? "\(item.kind.badgeTitle) · 引用" : item.kind.badgeTitle
    }
}

// MARK: - Unified Confirmation Dialog

struct ConfirmDialogOverlay: View {
    @ObservedObject var request: ConfirmRequest
    @ObservedObject private var router = RouterCoordinator.shared

    var body: some View {
        ZStack {
            Color.black.opacity(0.38)
                .ignoresSafeArea()
                .onTapGesture { router.activeConfirm = nil }

            VStack(alignment: .leading, spacing: 14) {
                Text(request.title)
                    .font(.system(size: 18, weight: .semibold))
                    .frame(maxWidth: .infinity, alignment: .center)
                Text(request.message)
                    .font(.system(size: 14))
                    .foregroundColor(.primary)
                    .fixedSize(horizontal: false, vertical: true)

                if request.showsDeleteOriginalToggle {
                    Toggle(isOn: $request.deleteOriginalChecked) {
                        Text("同时删除已保存的原文件").font(.system(size: 14))
                    }
                    .padding(.top, 2)
                    Text("关闭后仅移除 App 内记录，已保存到相册/目录的原文件保留。")
                        .font(.system(size: 11)).foregroundColor(.secondary)
                }

                HStack(spacing: 12) {
                    Button("取消") {
                        router.activeConfirm = nil // Cancel NEVER executes action
                    }
                    .font(.system(size: 15, weight: .medium))
                    .foregroundColor(.primary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 11)
                    .background(Color(.systemGray6))
                    .cornerRadius(11)

                    Button(request.confirmTitle) {
                        let callback = request.onConfirm
                        let flag = request.deleteOriginalChecked
                        router.activeConfirm = nil
                        callback(flag)
                    }
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 11)
                    .background(request.isDestructive ? Color.red : Color.blue)
                    .cornerRadius(11)
                }
            }
            .padding(20)
            .background(Color(.systemBackground))
            .cornerRadius(20)
            .padding(.horizontal, 36)
        }
    }
}

// MARK: - Settings Sub Pages

struct SettingsSubPageView: View {
    let subKey: String
    @ObservedObject private var settingsStore = SettingsStore.shared
    @ObservedObject private var router = RouterCoordinator.shared

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button(action: { router.popTopPushPage() }) {
                    HStack(spacing: 3) {
                        Image(systemName: "chevron.left")
                        Text("返回")
                    }
                }
                .frame(minHeight: 40)
                Spacer()
                Text(pageTitle).font(.system(size: 17, weight: .semibold))
                Spacer()
                Color.clear.frame(width: 56, height: 40)
            }
            .padding(.horizontal, 14)
            .frame(height: 54)
            .background(Color(.systemBackground))
            Divider()

            contentBody
        }
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
        .gesture(
            DragGesture().onEnded { value in
                if value.startLocation.x < 25 && value.translation.width > 70 { router.popTopPushPage() }
            }
        )
    }

    private var pageTitle: String {
        if subKey.hasPrefix("licenseText:") { return "许可证全文" }
        switch subKey {
        case "quality": return "默认下载清晰度"
        case "concurrency": return "同时下载任务数"
        case "threads": return "单任务下载线程数"
        case "licenses": return "开源许可证"
        case "legal": return "使用与版权说明"
        case "renew": return "侧载覆盖续签说明"
        case "developer": return "开发者设置"
        case "storageDetail": return "存储占用明细"
        default: return "设置"
        }
    }

    @ViewBuilder
    private var contentBody: some View {
        if subKey == "quality" {
            List {
                Section {
                    ForEach(AppConstants.defaultQualityOptions, id: \.self) { q in
                        Button(action: {
                            settingsStore.setDefaultQuality(q)
                        }) {
                            HStack {
                                Text(qualityText(q)).foregroundColor(.primary)
                                Spacer()
                                if settingsStore.settings.defaultQuality == q {
                                    Image(systemName: "checkmark").foregroundColor(.blue)
                                }
                            }
                        }
                    }
                } header: {
                    Text("默认下载清晰度仅影响视频档位，图片始终下载原图")
                }
            }
        } else if subKey == "concurrency" {
            List {
                Section(header: Text("超出并发上限的任务会进入排队，调小上限不会强行中断正在下载的任务")) {
                    ForEach(AppConstants.maxConcurrentDownloadsOptions, id: \.self) { n in
                        Button {
                            settingsStore.setMaxConcurrent(n)
                        } label: {
                            HStack {
                                Text("\(n) 个任务").foregroundColor(.primary)
                                Spacer()
                                if settingsStore.settings.maxConcurrentDownloads == n {
                                    Image(systemName: "checkmark").foregroundColor(.blue)
                                }
                            }
                        }
                    }
                }
            }
        } else if subKey == "threads" {
            List {
                Section {
                    ForEach(AppConstants.threadsPerDownloadOptions, id: \.self) { n in
                        Button {
                            settingsStore.setThreadsPerDownload(n)
                        } label: {
                            HStack {
                                Text(n == 0 ? "智能分配" : "\(n) 线程").foregroundColor(.primary)
                                Spacer()
                                if settingsStore.settings.threadsPerDownload == n {
                                    Image(systemName: "checkmark").foregroundColor(.blue)
                                }
                            }
                        }
                    }
                } footer: {
                    Text("智能分配会按文件大小选择 1～8 线程。所有任务合计最多 32 线程，不支持分片时使用单线程。")
                }
            }
        } else if subKey == "licenses" {
            List {
                licenseRow("MobileVLCKit (libVLC) · iOS 播放器", "3.7.3 · LGPL-2.1+（动态框架链接）", "MobileVLCKit-LGPLv2.1-LICENSE.txt")
                licenseRow("CcPlayer · HarmonyOS 播放器框架", "1.1.2 · Apache-2.0", "CcPlayer-Apache2-LICENSE.txt")
                licenseRow("IjkPlayer / FFmpeg · HarmonyOS 内核", "2.0.13 · LGPLv2.1 or later（动态库）", "IjkPlayer-LGPLv21-LICENSE.txt")
                licenseRow("KSPlayer（仅评估未采用）", "GPL-3.0（因许可证传染性未选用）", nil)
            }
        } else if subKey.hasPrefix("licenseText:") {
            let file = String(subKey.dropFirst("licenseText:".count))
            ScrollView {
                Text(loadTextResource(file))
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(.primary)
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(Color(.systemBackground))
        } else if subKey == "legal" {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    legalBlock("1. 个人使用与版权", "本工具仅供个人对已获授权或公开可访问的 X 媒体进行本地备份与学习使用。用户应自行遵守版权法律法规与 X 服务条款，不得将下载内容用于商业分发或公开传播。")
                    legalBlock("2. 账号与密码安全", "登录过程完全在 X 官方网页（x.com）内完成。原生不弹出密码输入框、不读取、不记录您的密码或二次验证码。会话 Cookie 加密存储在本机 Keychain 中，仅用于本机 WebView 保持登录状态，绝不上传至任何第三方解析服务。")
                    legalBlock("3. 内置解析引擎与外部请求", "解析功能作为原生模块内置在 App 内运行，不设自建后台服务器。纯图片直接在网页端内提取原图直链（零解析调用）；仅含视频/动图的公开推文 URL 会被直接发送到上游公开解析站（twittervideodownloader.com）解析出 CDN 地址，下载与播放字节流由 App 直连视频/图片 CDN。")
                    legalBlock("4. 能力边界", "不绕过私密/受保护账号权限、付费墙或地区限制，不支持 Spaces 实时语音流下载，不做后台定时自动抓取。")
                    legalBlock("5. 保存位置说明", "iOS 端下载的图片与视频均导出到系统照片 App 的「x download」（小写 x）相簿，归系统照片管理。删除记录时如不勾选删除原文件，相册中的文件依然保留。")
                    legalBlock("6. 个人侧载分发说明", "本 App 以个人侧载方式分发，不公开上架 App Store，请勿公开传播安装包牟利。")
                }
                .padding(16)
            }
        } else if subKey == "renew" {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    legalBlock("为什么需要覆盖重签", "使用免费 Apple ID 个人证书侧载时，签名证书有效期通常为 7 天，每台设备最多同时启用 3 个免费证书签名的 App。证书过期后系统会拒绝启动 App。")
                    legalBlock("覆盖续签 4 步（切勿先卸载）", "1. 在电脑上使用 Xcode（或 AltStore / SideStore 等侧载工具）重新构建并用您原来的 Apple ID 签名。\n2. 保持 Bundle ID 完全一致（本工程固定为 \(AppConstants.bundleIdExample)，首次安装前确定后请一直不要改）。\n3. 直接覆盖安装到同一台 iPhone（安装前确认没有删除桌面上的旧 App 图标）。\n4. 重新打开 App，登录 Cookie、下载数据库、未导出任务与快照全部保留。")
                    legalBlock("千万不要点「卸载 App」", "iOS 卸载 App 会清空整个沙箱容器，包括未导出的 .part 下载临时文件、下载任务记录和浏览快照。\n注意：已经导出到系统照片「x download」相簿的文件归照片 App 管理，不受卸载影响。")
                    legalBlock("开发者模式开启说明", "iOS 16 及以上侧载后首次启动若被系统拦截，请进入：系统「设置」→「隐私与安全性」→「开发者模式」，开启后按提示重启手机，重启确认开启开发者模式后即可打开 App。")
                    legalBlock("到期提醒说明", "本页签名有效期读取自安装包内嵌的 embedded.mobileprovision 描述文件 ExpirationDate 字段（非个人描述文件签名包不显示该项）。到期前 3 天 App 会在首页和设置页给出续签提醒。")
                }
                .padding(16)
            }
        } else if subKey == "developer" {
            DeveloperSettingsView()
        } else if subKey == "storageDetail" {
            StorageDetailView()
        }
    }

    private func qualityText(_ q: String) -> String {
        switch q {
        case "1080p": return "1080p"
        case "720p": return "720p"
        case "480p": return "480p"
        default: return "最高清晰度（推荐）"
        }
    }

    private func licenseRow(_ title: String, _ subtitle: String, _ file: String?) -> some View {
        Group {
            if let f = file {
                Button(action: { router.pushSettingsSub("licenseText:" + f) }) {
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(title).foregroundColor(.primary).font(.system(size: 14, weight: .medium))
                            Text(subtitle).font(.system(size: 12)).foregroundColor(.secondary)
                        }
                        Spacer()
                        Image(systemName: "chevron.right").font(.system(size: 12)).foregroundColor(.secondary)
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.system(size: 14, weight: .medium))
                    Text(subtitle).font(.system(size: 12)).foregroundColor(.secondary)
                }
            }
        }
    }

    private func loadTextResource(_ fileName: String) -> String {
        let ext = (fileName as NSString).pathExtension
        let base = (fileName as NSString).deletingPathExtension
        if let url = Bundle.main.url(forResource: base, withExtension: ext),
           let s = try? String(contentsOf: url, encoding: .utf8) {
            return s
        }
        return "未找到内置许可证文本文件：\(fileName)"
    }

    private func legalBlock(_ title: String, _ body: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.system(size: 15, weight: .semibold))
            Text(body).font(.system(size: 13)).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.systemBackground))
        .cornerRadius(12)
    }
}

private struct DeveloperSettingsView: View {
    @ObservedObject private var settingsStore = SettingsStore.shared
    @ObservedObject private var router = RouterCoordinator.shared

    @State private var totalReqs = 0
    @State private var cacheHits = 0
    @State private var failures = 0
    @State private var lastLatency = 0
    @State private var shareItems: [Any]? = nil

    var body: some View {
        List {
            Section(header: Text("内置解析引擎运行统计（无后端服务器）")) {
                HStack { Text("累计上游请求次数"); Spacer(); Text("\(totalReqs)").foregroundColor(.secondary) }
                HStack { Text("4 分钟缓存命中次数"); Spacer(); Text("\(cacheHits)").foregroundColor(.secondary) }
                HStack { Text("失败次数"); Spacer(); Text("\(failures)").foregroundColor(.secondary) }
                HStack { Text("最近一次上游耗时"); Spacer(); Text("\(lastLatency) ms").foregroundColor(.secondary) }
                Button("刷新统计") { refreshStats() }
            }

            Section(header: Text("缓存与故障注入测试"), footer: Text("开启「模拟上游故障」后，内置解析引擎会在本地直接抛出 upstream_error，用于测试部分失败下图片仍可勾选下载、视频失败重试等容错链路。")) {
                Button("清空解析缓存（4 分钟结果缓存）") {
                    Task {
                        await ParseEngine.shared.clearCache()
                        await MainActor.run { router.showToast("解析缓存已清空") }
                    }
                }
                Toggle("模拟上游解析故障（upstream_error）", isOn: Binding(
                    get: { settingsStore.settings.devSimulateUpstreamFailure },
                    set: { settingsStore.setDevSimulateFailure($0) }
                ))
            }

            Section(header: Text("诊断与日志（脱敏）")) {
                Button("导出脱敏诊断日志") {
                    if let url = try? DiagnosticsKit.shared.exportFileURL() {
                        shareItems = [url]
                    } else {
                        router.showToast("日志导出失败")
                    }
                }
                Button("清理本地播放临时缓存") {
                    StorageExporter.shared.cleanPlaybackTempCache()
                    router.showToast("播放临时缓存已清理")
                }
            }

            Section(footer: Text("解析模块已原生集成进 App 进程，不提供远程服务器 Base URL 或 API Key 配置。")) {
                HStack {
                    Text("当前架构"); Spacer(); Text("App 内置解析引擎").foregroundColor(.secondary)
                }
            }
        }
        .onAppear { refreshStats() }
        .sheet(isPresented: Binding(get: { shareItems != nil }, set: { if !$0 { shareItems = nil } })) {
            if let items = shareItems {
                ShareSheet(activityItems: items)
            }
        }
    }

    private func refreshStats() {
        Task {
            let s = await ParseEngine.shared.getStats()
            await MainActor.run {
                totalReqs = s.totalRequests
                cacheHits = s.cacheHits
                failures = s.failures
                lastLatency = s.lastUpstreamLatencyMs
            }
        }
    }
}

private struct StorageDetailView: View {
    @ObservedObject private var router = RouterCoordinator.shared
    @State private var snapBytes: Int64 = 0
    @State private var partialBytes: Int64 = 0

    var body: some View {
        List {
            Section(header: Text("沙箱占用明细（不含已导出到相册的文件）")) {
                HStack { Text("浏览快照缓存"); Spacer(); Text(String(format: "%.2f MB", Double(snapBytes)/1048576.0)).foregroundColor(.secondary) }
                HStack { Text("下载临时文件（.part）"); Spacer(); Text(String(format: "%.2f MB", Double(partialBytes)/1048576.0)).foregroundColor(.secondary) }
            }
            Section(header: Text("清理操作")) {
                Button("清理浏览快照") {
                    router.requestClearSnapshotsConfirm { refresh() }
                }
                .foregroundColor(.red)
            }
        }
        .onAppear { refresh() }
    }

    private func refresh() {
        snapBytes = SnapshotStore.shared.storageBytes()
        partialBytes = DownloadDB.partialStorageBytes()
    }
}

struct ShareSheet: UIViewControllerRepresentable {
    let activityItems: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        return UIActivityViewController(activityItems: activityItems, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
