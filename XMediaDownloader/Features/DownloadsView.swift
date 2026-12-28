import SwiftUI

struct DownloadsView: View {
    @ObservedObject private var scheduler = DownloadScheduler.shared
    @ObservedObject private var settingsStore = SettingsStore.shared
    @ObservedObject private var router = RouterCoordinator.shared

    @State private var segment: String = "active" // "active" | "completed"
    @State private var batchMode = false
    @State private var selectedIds: Set<String> = []
    @State private var segInitDone = false

    private var currentList: [DownloadTask] {
        segment == "active" ? scheduler.activeTasks : scheduler.completedTasks
    }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            segmentControl
            Divider()

            ZStack {
                // Keep both lists mounted so each retains its own scroll position (PRD §9.1)
                taskListView(items: scheduler.activeTasks, isCompletedSegment: false)
                    .opacity(segment == "active" ? 1 : 0)
                    .allowsHitTesting(segment == "active")

                taskListView(items: scheduler.completedTasks, isCompletedSegment: true)
                    .opacity(segment == "completed" ? 1 : 0)
                    .allowsHitTesting(segment == "completed")
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(.systemGroupedBackground))

            if batchMode {
                batchBottomBar
            }
        }
        .background(Color(.systemGroupedBackground))
        .onAppear {
            if !segInitDone {
                segment = settingsStore.settings.downloadSeg == "completed" ? "completed" : "active"
                segInitDone = true
            }
            scheduler.refreshFromDB()
        }
    }

    private var topBar: some View {
        HStack {
            if batchMode {
                Button("取消") {
                    batchMode = false
                    selectedIds.removeAll()
                }
                .font(.system(size: 16))
                .frame(minHeight: 40)

                Spacer()
                Text("已选 \(selectedIds.count) 项")
                    .font(.system(size: 17, weight: .semibold))
                Spacer()

                Button(isAllCurrentSelected ? "取消全选" : "全选") {
                    let currentIds = Set(currentList.map { $0.id })
                    if isAllCurrentSelected {
                        selectedIds.subtract(currentIds)
                    } else {
                        selectedIds.formUnion(currentIds)
                    }
                }
                .font(.system(size: 15))
                .disabled(currentList.isEmpty)
                .frame(minHeight: 40)
            } else {
                Text("下载")
                    .font(.system(size: 22, weight: .bold))
                Spacer()
                if !currentList.isEmpty {
                    Button("管理") {
                        batchMode = true
                        selectedIds.removeAll()
                    }
                    .font(.system(size: 16, weight: .medium))
                    .frame(minHeight: 40)
                }
                if segment == "active" {
                    Button("全部暂停") {
                        let ids = scheduler.activeTasks.filter(\.canPause).map(\.id)
                        if !ids.isEmpty { scheduler.pause(ids: ids) }
                    }
                    .font(.system(size: 14, weight: .medium))
                    .buttonStyle(.bordered)
                    .disabled(!scheduler.activeTasks.contains(where: \.canPause))
                    Button("开始下载") {
                        let ids = scheduler.activeTasks.filter(\.canStartFromList).map(\.id)
                        if !ids.isEmpty { resumeWithWifiCheck(ids: ids) }
                    }
                    .font(.system(size: 14, weight: .semibold))
                    .buttonStyle(.borderedProminent)
                    .disabled(!scheduler.activeTasks.contains(where: \.canStartFromList))
                }
            }
        }
        .padding(.horizontal, 16)
        .frame(height: 54)
        .background(Color(.systemBackground))
    }

    private var isAllCurrentSelected: Bool {
        !currentList.isEmpty && currentList.allSatisfy { selectedIds.contains($0.id) }
    }

    private var segmentControl: some View {
        HStack(spacing: 6) {
            segmentButton(title: "正在下载 (\(scheduler.activeCount))", value: "active")
            segmentButton(title: "已下载 (\(scheduler.completedCount))", value: "completed")
        }
        .padding(4)
        .background(Color(.systemGray6))
        .cornerRadius(11)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(Color(.systemBackground))
    }

    private func segmentButton(title: String, value: String) -> some View {
        Button(action: {
            guard segment != value else { return }
            // Switching segment exits batch mode and clears selection (prevents cross-list accidental deletion)
            batchMode = false
            selectedIds.removeAll()
            segment = value
            settingsStore.setDownloadSegment(value)
        }) {
            Text(title)
                .font(.system(size: 14, weight: segment == value ? .semibold : .regular))
                .foregroundColor(segment == value ? .primary : .secondary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .background(segment == value ? Color(.systemBackground) : Color.clear)
                .cornerRadius(8)
                .shadow(color: segment == value ? Color.black.opacity(0.08) : .clear, radius: 2, y: 1)
        }
        .buttonStyle(.plain)
    }

    private func taskListView(items: [DownloadTask], isCompletedSegment: Bool) -> some View {
        Group {
            if items.isEmpty {
                VStack(spacing: 12) {
                    Spacer()
                    Image(systemName: isCompletedSegment ? "checkmark.circle" : "tray")
                        .font(.system(size: 46)).foregroundColor(.secondary.opacity(0.5))
                    Text(isCompletedSegment ? "还没有已下载完成的文件" : "暂无进行中的下载任务")
                        .font(.system(size: 15)).foregroundColor(.secondary)
                    Text(isCompletedSegment ? "下载完成的文件会导出到系统照片「x download」相簿" : "在推文页点击媒体下载按钮即可添加任务")
                        .font(.system(size: 12)).foregroundColor(.secondary.opacity(0.8))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 30)
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 10) {
                        ForEach(items) { task in
                            DownloadTaskCardView(
                                task: task,
                                isCompleted: isCompletedSegment,
                                batchMode: batchMode,
                                isSelected: selectedIds.contains(task.id),
                                speed: scheduler.speeds[task.id] ?? 0,
                                onToggleSelect: {
                                    if selectedIds.contains(task.id) { selectedIds.remove(task.id) }
                                    else { selectedIds.insert(task.id) }
                                },
                                onOpenMedia: { openCompletedOrLocal(task) },
                                onAction: { action in handleCardAction(action, task: task) }
                            )
                            .padding(.horizontal, 12)
                        }
                    }
                    .padding(.vertical, 10)
                    .padding(.bottom, 8)
                }
            }
        }
    }

    private func openCompletedOrLocal(_ t: DownloadTask) {
        guard !batchMode else { return }
        guard t.status == .completed else { return }

        // Check if original file still exists (PRD §7.5 外部文件丢失处理)
        if !StorageExporter.shared.assetExists(t) {
            router.activeConfirm = ConfirmRequest(
                title: "原文件不存在",
                message: "该文件已在系统相册中被移除。可移除本下载记录后重新下载，历史记录不会指向已丢失的文件。",
                confirmTitle: "移除记录",
                isDestructive: true,
                onConfirm: { [weak scheduler] _ in
                    Task { @MainActor in await scheduler?.deleteTasks(ids: [t.id], deleteOriginalFiles: false) }
                }
            )
            return
        }

        if t.kind.isVideoLike {
            let item = PlayerItem(
                title: t.fileName,
                videoIndex: t.videoIndex ?? 1,
                width: t.width ?? 0,
                height: t.height ?? 0,
                posterUrl: t.thumbRemoteUrl,
                localTask: t,
                quality: t.quality,
                tweetId: t.tweetId,
                tweetUrl: t.tweetUrl,
                originTab: "downloaded"
            )
            router.openPlayer(items: [item], initialVideoIndex: t.videoIndex ?? 1)
        } else {
            // Resolve local full-resolution file URL from PhotoKit so offline image viewing works
            let completedImages = scheduler.completedTasks.filter { $0.kind == .image }
            let items = completedImages
            Task { @MainActor in
                var seq: [ImageSequenceItem] = []
                var tappedIdx = 0
                for (idx, imgTask) in items.enumerated() {
                    var localPath: String? = nil
                    if let url = try? await StorageExporter.shared.playableFileURL(for: imgTask) {
                        localPath = url.path
                    }
                    let orig = imgTask.remoteUrl
                    let u = RangeSupport.pbsUrls(orig)
                    seq.append(ImageSequenceItem(
                        urlOrig: orig,
                        urlLarge: u.urlLarge,
                        previewUrl: u.previewUrl,
                        imageMediaKey: imgTask.imageMediaKey ?? u.id,
                        imageIndex: idx + 1,
                        mediaOrder: imgTask.mediaOrder,
                        localFilePath: localPath,
                        sourceTask: imgTask
                    ))
                    if imgTask.id == t.id { tappedIdx = idx }
                }
                router.openImageViewer(items: seq, initialIndex: tappedIdx, tweetId: t.tweetId, tweetUrl: t.tweetUrl)
            }
        }
    }

    enum CardAction {
        case pause, resume, delete, authorizeSave, openSettings
    }

    private func handleCardAction(_ action: CardAction, task: DownloadTask) {
        switch action {
        case .pause:
            scheduler.pause(ids: [task.id])
        case .resume:
            resumeWithWifiCheck(ids: [task.id])
        case .authorizeSave:
            Task { await scheduler.authorizeAndSave(id: task.id) }
        case .openSettings:
            StorageExporter.shared.openSystemSettings()
        case .delete:
            if task.isCompleted {
                router.activeConfirm = ConfirmRequest(
                    title: "删除下载记录？",
                    message: "文件大小：\(DownloadTask.byteString(task.fileSizeSaved ?? task.downloadedBytes))。\n取消勾选「同时删除原文件」时仅删除记录，照片相簿中的文件会保留。",
                    confirmTitle: "确认删除",
                    isDestructive: true,
                    showsDeleteOriginalToggle: true,
                    deleteOriginalChecked: true,
                    onConfirm: { [weak scheduler] deleteOriginal in
                        Task { @MainActor in _ = await scheduler?.deleteTasks(ids: [task.id], deleteOriginalFiles: deleteOriginal) }
                    }
                )
            } else {
                router.activeConfirm = ConfirmRequest(
                    title: "删除该下载任务？",
                    message: "进行中的任务将停止并清除已下载的临时进度，此操作不可恢复。",
                    confirmTitle: "确认删除",
                    isDestructive: true,
                    onConfirm: { [weak scheduler] _ in
                        Task { @MainActor in _ = await scheduler?.deleteTasks(ids: [task.id], deleteOriginalFiles: false) }
                    }
                )
            }
        }
    }

    private func resumeWithWifiCheck(ids: [String]) {
        if scheduler.needsCellularConfirmation(ids: ids) {
            router.activeConfirm = ConfirmRequest(
                title: "当前使用移动网络",
                message: "已开启「仅 Wi-Fi 下载」，当前非 Wi-Fi 环境。本次确认后所选任务将使用移动数据立即下载。",
                confirmTitle: "本次使用蜂窝",
                onConfirm: { [weak scheduler] _ in
                    scheduler?.resumeManual(ids: ids, ignoreWifiOnce: true)
                }
            )
        } else {
            scheduler.resumeManual(ids: ids)
        }
    }

    private var batchBottomBar: some View {
        VStack(spacing: 8) {
            Divider()
            if segment == "active" {
                HStack(spacing: 10) {
                    batchButton(title: "批量暂停", bg: Color(.systemGray5), fg: .primary) {
                        let s = DownloadScheduler.summary(ids: Array(selectedIds), candidates: scheduler.activeTasks) { $0.canPause }
                        router.activeConfirm = ConfirmRequest(
                            title: "批量暂停确认",
                            message: "确定暂停选中的任务吗？本次选中 \(s.totalSelected) 项，其中 \(s.actionableCount) 个正在下载或排队的任务将被暂停（已下载进度保留），其余 \(s.skippedCount) 个已是暂停/结束态将自动跳过。",
                            confirmTitle: "确认暂停",
                            onConfirm: { _ in
                                self.scheduler.pause(ids: Array(self.selectedIds))
                            }
                        )
                    }
                    batchButton(title: "批量下载", bg: .blue, fg: .white) {
                        let s = DownloadScheduler.summary(ids: Array(selectedIds), candidates: scheduler.activeTasks) { $0.canResumeOrRetry }
                        let needCell = self.scheduler.needsCellularConfirmation(ids: Array(self.selectedIds).filter { DownloadDB.shared.fetch(id: $0)?.canResumeOrRetry == true })
                        var msg = "确定开始/继续下载选中的任务吗？本次选中 \(s.totalSelected) 项，可执行 \(s.actionableCount) 项（已跳过正在下载/排队中的 \(s.skippedCount) 项）。任务将立即下载，不受“立即下载”开关关闭的影响。"
                        if needCell { msg += "\n当前非 Wi-Fi，确认后本次使用移动网络下载。" }
                        self.router.activeConfirm = ConfirmRequest(
                            title: "批量下载确认",
                            message: msg,
                            confirmTitle: "确认下载",
                            onConfirm: { _ in
                                self.scheduler.resumeManual(ids: Array(self.selectedIds), ignoreWifiOnce: needCell)
                            }
                        )
                    }
                    batchButton(title: "批量删除", bg: Color.red.opacity(0.12), fg: .red) {
                        self.router.activeConfirm = ConfirmRequest(
                            title: "批量删除确认",
                            message: "确定删除选中的 \(self.selectedIds.count) 个下载任务吗？进行中的任务将停止并清除已下载的临时进度，此操作不可恢复。",
                            confirmTitle: "确认删除",
                            isDestructive: true,
                            onConfirm: { _ in
                                let ids = Array(self.selectedIds)
                                Task { @MainActor in
                                    _ = await self.scheduler.deleteTasks(ids: ids, deleteOriginalFiles: false)
                                    self.selectedIds.removeAll()
                                    self.batchMode = false
                                }
                            }
                        )
                    }
                }
            } else {
                batchButton(title: "批量删除", bg: Color.red.opacity(0.12), fg: .red) {
                    let chosen = self.scheduler.completedTasks.filter { self.selectedIds.contains($0.id) }
                    let totalSize = chosen.reduce(Int64(0)) { $0 + ($1.fileSizeSaved ?? $1.downloadedBytes) }
                    self.router.activeConfirm = ConfirmRequest(
                        title: "批量删除已下载",
                        message: "已选 \(self.selectedIds.count) 个文件，共占用约 \(DownloadTask.byteString(totalSize))。\n若用户在系统删除弹窗中点取消，App 内记录将全部保留。",
                        confirmTitle: "确认删除",
                        isDestructive: true,
                        showsDeleteOriginalToggle: true,
                        deleteOriginalChecked: true,
                        onConfirm: { deleteOriginal in
                            let ids = Array(self.selectedIds)
                            Task { @MainActor in
                                let ok = await self.scheduler.deleteTasks(ids: ids, deleteOriginalFiles: deleteOriginal)
                                if ok {
                                    self.selectedIds.removeAll()
                                    self.batchMode = false
                                }
                            }
                        }
                    )
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color(.systemBackground))
    }

    private func batchButton(title: String, bg: Color, fg: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(selectedIds.isEmpty ? Color.gray : fg)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 11)
                .background(selectedIds.isEmpty ? Color(.systemGray6) : bg)
                .cornerRadius(10)
        }
        .disabled(selectedIds.isEmpty)
    }
}

private struct DownloadTaskCardView: View {
    let task: DownloadTask
    let isCompleted: Bool
    let batchMode: Bool
    let isSelected: Bool
    let speed: Double
    let onToggleSelect: () -> Void
    let onOpenMedia: () -> Void
    let onAction: (DownloadsView.CardAction) -> Void

    var body: some View {
        VStack(spacing: 8) {
            HStack(alignment: .top, spacing: 10) {
                if batchMode {
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 21))
                        .foregroundColor(isSelected ? .blue : .gray)
                        .frame(width: 28, height: 44)
                }

                thumbnailView
                    .frame(width: 66, height: 66)
                    .clipShape(RoundedRectangle(cornerRadius: 9))

                VStack(alignment: .leading, spacing: 4) {
                    Text(task.fileName)
                        .font(.system(size: 13, weight: .medium))
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)

                    HStack(spacing: 6) {
                        Image(systemName: "clock").font(.system(size: 10))
                        Text(DownloadTask.formatMinuteTime(isCompleted ? task.completedAt : task.createdAt))
                            .font(.system(size: 11))
                        if task.sourceKind == .quoted {
                            Text("引用媒体").font(.system(size: 9, weight: .medium)).foregroundColor(.blue)
                                .padding(.horizontal, 4).padding(.vertical, 1).background(Color.blue.opacity(0.1)).cornerRadius(3)
                        }
                    }
                    .foregroundColor(.secondary)

                    if isCompleted {
                        Text(DownloadTask.byteString(task.fileSizeSaved ?? task.downloadedBytes))
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(.secondary)
                    } else {
                        HStack(spacing: 4) {
                            Text("已下载 \(DownloadTask.byteString(task.downloadedBytes)) / 总大小 \(task.totalBytes > 0 ? DownloadTask.byteString(task.totalBytes) : "--")")
                                .monospacedDigit().foregroundColor(.secondary)
                            if task.status == .downloading {
                                Text(DownloadTask.speedText(speed))
                                    .monospacedDigit().foregroundColor(.blue)
                                    .frame(width: 66, alignment: .trailing)
                            }
                        }
                        .font(.system(size: 11))
                        .lineLimit(1).minimumScaleFactor(0.75)
                    }
                }
                Spacer(minLength: 0)
            }

            if !isCompleted {
                HStack(spacing: 8) {
                    if task.totalBytes > 0 {
                        ProgressView(value: task.progressFraction)
                            .progressViewStyle(LinearProgressViewStyle(tint: .blue))
                        Text(task.progressPercentText)
                            .monospacedDigit().font(.system(size: 11, weight: .medium)).foregroundColor(.blue).frame(width: 34, alignment: .trailing)
                    } else {
                        ProgressView()
                            .scaleEffect(0.65)
                        Text(task.status == .downloading ? "获取大小…" : "0%")
                            .font(.system(size: 11)).foregroundColor(.secondary)
                    }
                }

                HStack {
                    Text(task.statusText)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(statusColor)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(statusColor.opacity(0.12))
                        .cornerRadius(5)
                    Spacer()
                }

                if let msg = task.errorMessage, !msg.isEmpty, task.status == .failed || task.status == .pendingAuth {
                    Text(msg).font(.system(size: 11)).foregroundColor(.red.opacity(0.85)).lineLimit(2)
                }

                if !batchMode {
                    actionButtons
                }
            } else if !batchMode {
                HStack {
                    Spacer()
                    Text(task.kind.isVideoLike ? "点击播放" : "点击查看大图")
                        .font(.system(size: 11)).foregroundColor(.blue)
                }
            }
        }
        .padding(12)
        .background(Color(.systemBackground))
        .cornerRadius(14)
        .shadow(color: Color.black.opacity(0.04), radius: 3, y: 1)
        .contentShape(Rectangle())
        .onTapGesture {
            if batchMode { onToggleSelect() }
            else if isCompleted { onOpenMedia() }
        }
    }

    @ViewBuilder
    private var thumbnailView: some View {
        ZStack(alignment: .bottomTrailing) {
            if let local = task.thumbLocalPath, let img = UIImage(contentsOfFile: local) {
                Image(uiImage: img).resizable().scaledToFill()
            } else if let remote = task.thumbRemoteUrl, let url = URL(string: remote) {
                AsyncImage(url: url) { phase in
                    switch phase {
                    case .success(let image): image.resizable().scaledToFill()
                    default: Color(.systemGray5)
                    }
                }
            } else {
                Color(.systemGray5)
            }

            Image(systemName: task.kind.isVideoLike ? "play.fill" : "photo")
                .font(.system(size: 10, weight: .bold))
                .foregroundColor(.white)
                .padding(4)
                .background(Color.black.opacity(0.55))
                .clipShape(RoundedRectangle(cornerRadius: 5))
                .padding(3)
        }
    }

    private var statusColor: Color {
        switch task.status {
        case .downloading, .queued, .preparing: return .blue
        case .paused: return task.pauseReason == .autoStartOff ? .orange : .secondary
        case .pendingAuth, .waitingWifi, .saving: return .orange
        case .failed: return .red
        case .completed: return .green
        }
    }

    @ViewBuilder
    private var actionButtons: some View {
        HStack(spacing: 10) {
            if task.status == .pendingAuth {
                actionBtn("授权并保存", primary: true) { onAction(.authorizeSave) }
                actionBtn("去系统设置", primary: false) { onAction(.openSettings) }
            } else if task.status == .failed && task.pendingSave {
                actionBtn("重新保存", primary: true) { onAction(.authorizeSave) }
            } else {
                if task.canPause {
                    actionBtn("暂停", primary: false) { onAction(.pause) }
                }
                if task.canResumeOrRetry {
                    actionBtn(task.status == .failed ? "重试" : "继续", primary: true) { onAction(.resume) }
                }
            }
            Spacer(minLength: 8)
            actionBtn("删除", primary: false, danger: true) { onAction(.delete) }
        }
        .padding(.top, 2)
    }

    private func actionBtn(_ title: String, primary: Bool, danger: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(danger ? .red : (primary ? .white : .primary))
                .padding(.horizontal, 13)
                .padding(.vertical, 7)
                .background(danger ? Color.red.opacity(0.1) : (primary ? Color.blue : Color(.systemGray6)))
                .cornerRadius(8)
        }
        .buttonStyle(.plain)
    }
}
