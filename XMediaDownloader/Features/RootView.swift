import SwiftUI

struct RootView: View {
    @ObservedObject private var router = RouterCoordinator.shared
    @ObservedObject private var settingsStore = SettingsStore.shared
    @ObservedObject private var scheduler = DownloadScheduler.shared
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        ZStack {
            // Main 4-tab shell with persistent bottom menu (order: 推文、搜索、下载、设置)
            VStack(spacing: 0) {
                ZStack {
                    // Resident WebViews: ALWAYS in hierarchy, opacity/zIndex toggled on switch -> ZERO reload & ZERO scroll loss
                    BusinessWebTabView(kind: .home)
                        .opacity(router.selectedTab == .home ? 1 : 0)
                        .allowsHitTesting(router.selectedTab == .home)
                        .zIndex(router.selectedTab == .home ? 2 : 0)

                    BusinessWebTabView(kind: .search)
                        .opacity(router.selectedTab == .search ? 1 : 0)
                        .allowsHitTesting(router.selectedTab == .search)
                        .zIndex(router.selectedTab == .search ? 2 : 1)

                    if router.selectedTab == .downloads {
                        DownloadsView()
                            .zIndex(3)
                    }
                    if router.selectedTab == .settings {
                        SettingsView()
                            .zIndex(3)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                bottomTabBar
            }
            .background(Color(.systemBackground))

            // Layer 2: native pushed pages (P-07 notifications / P-08 external / settings subpages)
            if let top = router.pushStack.last {
                PushPageHost(page: top)
                    .background(Color(.systemBackground))
                    .zIndex(10)
                    .transition(.move(edge: .trailing))
            }

            // Layer 3: P-05 Login full-screen container
            if let lp = router.loginPresentation {
                LoginOverlayView(login: lp)
                    .zIndex(20)
                    .transition(.move(edge: .bottom))
            }

            // Layer 4: M-01 Media selection bottom sheet
            if let draft = router.mediaPickerDraft {
                MediaPickerSheetView(draftBinding: Binding(
                    get: { router.mediaPickerDraft ?? draft },
                    set: { router.mediaPickerDraft = $0 }
                ))
                .zIndex(30)
                .transition(.opacity)
            }

            // Layer 5: Unified confirmation dialog (M-02/M-03/M-04/M-05)
            if let confirm = router.activeConfirm {
                ConfirmDialogOverlay(request: confirm)
                    .zIndex(40)
                    .transition(.opacity)
            }

            // Layer 6: Full-screen image viewer (P-10)
            if let launch = router.activeImageViewer {
                ImageViewerHostRepresentable(
                    launch: launch,
                    onClosed: { router.activeImageViewer = nil },
                    onToast: { msg in router.showToast(msg) }
                )
                .ignoresSafeArea()
                .zIndex(50)
            }

            // Layer 7: MobileVLCKit player (P-09) is presented modally via PlayerPresenter (.fullScreen)
            // so it gets its own full-screen view controller hierarchy for real landscape rotation and modal dismissal.

            // Layer 8: Toast with optional action button
            if let text = router.toastText {
                VStack {
                    Spacer()
                    HStack(spacing: 12) {
                        Text(text)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundColor(.white)
                            .multilineTextAlignment(.leading)
                            .lineLimit(3)
                        if let actionTitle = router.toastActionTitle, let act = router.toastAction {
                            Button(actionTitle) {
                                act()
                                router.dismissToast()
                            }
                            .font(.system(size: 13, weight: .bold))
                            .foregroundColor(Color(red: 0.45, green: 0.82, blue: 1.0))
                            .padding(.vertical, 4)
                            .padding(.horizontal, 8)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 11)
                    .background(Color.black.opacity(0.86))
                    .cornerRadius(14)
                    .padding(.horizontal, 20)
                    .padding(.bottom, router.pushStack.isEmpty && router.activePlayerSession == nil ? 88 : 40)
                }
                .allowsHitTesting(router.toastAction != nil)
                .zIndex(80)
                .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: router.pushStack.count)
        .onAppear { router.start() }
        .onChange(of: scenePhase) { phase in
            if phase == .background || phase == .inactive {
                // Persist cookies, session URLs and scroll anchors so force-quit after background restores position
                // .inactive covers app-switcher swipe-to-kill where .background window is too short for async JS
                WebContainerManager.shared.captureAllAnchorsAndSaveOnBackground()
            } else if phase == .active {
                DownloadScheduler.shared.onAppBecameActive()
                Task { await SessionManager.shared.refreshFromWebKitCookies() }
            }
        }
    }

    private var bottomTabBar: some View {
        VStack(spacing: 0) {
            Divider()
            HStack(spacing: 0) {
                ForEach(TabId.allCases, id: \.self) { tab in
                    Button(action: { router.selectTab(tab) }) {
                        VStack(spacing: 3) {
                            ZStack(alignment: .topTrailing) {
                                Image(systemName: tab.icon)
                                    .font(.system(size: 21, weight: router.selectedTab == tab ? .semibold : .regular))
                                    .frame(height: 24)
                                if tab == .downloads && scheduler.activeCount > 0 {
                                    Text(scheduler.activeCount > 99 ? "99+" : "\(scheduler.activeCount)")
                                        .font(.system(size: 10, weight: .bold))
                                        .foregroundColor(.white)
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 1)
                                        .background(Color.red)
                                        .clipShape(Capsule())
                                        .offset(x: 14, y: -6)
                                }
                            }
                            Text(tab.title)
                                .font(.system(size: 11, weight: router.selectedTab == tab ? .semibold : .regular))
                        }
                        .foregroundColor(router.selectedTab == tab ? .blue : Color.secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 6)
                        .padding(.bottom, 4)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(tab.title)
                }
            }
            .frame(height: 52)
            .background(Color(.systemBackground))
        }
        .background(Color(.systemBackground).ignoresSafeArea(edges: .bottom))
    }
}
