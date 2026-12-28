import SwiftUI

struct BusinessWebTabView: View {
    let kind: WebContainerKind

    @ObservedObject private var webManager = WebContainerManager.shared
    @ObservedObject private var sessionManager = SessionManager.shared
    @ObservedObject private var router = RouterCoordinator.shared

    @State private var forceInlineWeb = false
    @State private var residentBoxId: String?

    private var box: WebBox {
        let b = webManager.ensureResidentBox(for: kind)
        return b
    }

    var body: some View {
        let b = box
        let isSearch = kind == .search
        VStack(spacing: 0) {
            // Back follows web history. Reset always opens Explore in the search tab.
            HStack(spacing: 8) {
                Button(action: {
                    if b.webView.canGoBack {
                        b.goBackInWeb() // Strictly history back, never reload root
                    }
                }) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundColor(b.webView.canGoBack ? .primary : Color.secondary.opacity(0.35))
                        .frame(width: 40, height: 40)
                }
                .disabled(!b.webView.canGoBack)
                .accessibilityLabel("返回")
                .frame(width: isSearch ? 64 : 40, alignment: .leading)

                VStack(spacing: 2) {
                    Text(b.displayTitle)
                        .font(.system(size: 17, weight: .semibold))
                        .lineLimit(1)
                    if b.kind == .external, let d = b.domainBadge {
                        Text(d).font(.system(size: 10)).foregroundColor(.secondary)
                    } else if b.isReplayMode {
                        Text(isSearch ? "快照回放中 · 重置返回探索页" : "快照回放中 · 手动刷新拉取最新")
                            .font(.system(size: 10)).foregroundColor(.orange)
                    } else {
                        Text(TweetURLNormalizer.isTrustedXHost(URL(string: b.currentURLString)?.host) ? "X 网页容器 · 保活中" : "")
                            .font(.system(size: 10)).foregroundColor(.secondary).lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .center)

                Button(action: {
                    router.manualRefreshCurrent(source: kind, boxOverride: b)
                }) {
                    if isSearch {
                        HStack(spacing: 3) {
                            Image(systemName: "arrow.counterclockwise")
                            Text("重置")
                        }
                        .font(.system(size: 15, weight: .medium))
                        .frame(width: 64, height: 44)
                    } else {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 17, weight: .medium))
                            .foregroundColor(b.isManualRefreshing ? .secondary : Color.blue)
                            .rotationEffect(.degrees(b.isManualRefreshing ? 360 : 0))
                            .frame(width: 40, height: 40)
                    }
                }
                .disabled(b.isManualRefreshing || (isSearch && b.webView.url == nil))
                .accessibilityLabel(isSearch ? "重置搜索，返回探索页" : "刷新")
            }
            .padding(.horizontal, 8)
            .frame(height: 52)
            .background(Color(.systemBackground))

            Divider()

            if router.showHomeSigningTip, kind == .home, let warn = router.signingWarningMessage {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundColor(.orange).font(.system(size: 13))
                    Text(warn).font(.system(size: 11)).foregroundColor(.primary).lineLimit(2)
                    Spacer(minLength: 4)
                    Button("续签说明") { router.pushSettingsSub("renew") }.font(.system(size: 11, weight: .medium))
                    Button(action: { router.showHomeSigningTip = false }) {
                        Image(systemName: "xmark").font(.system(size: 11)).foregroundColor(.secondary)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(Color.orange.opacity(0.12))
            }

            // Keep-alive container vs login guide
            if sessionManager.isLoggedIn || forceInlineWeb || b.webView.url != nil {
                WebBoxView(box: b)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                loginPromptView(box: b)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color(.systemGroupedBackground))
            }
        }
        .background(Color(.systemBackground))
    }

    private func loginPromptView(box: WebBox) -> some View {
        VStack(spacing: 16) {
            Spacer()
            Image(systemName: "person.crop.circle.badge.questionmark")
                .font(.system(size: 56))
                .foregroundColor(.blue.opacity(0.75))
            Text(kind == .home ? "登录后查看 X 首页时间线" : "登录后查看 X 探索页与搜索")
                .font(.system(size: 18, weight: .semibold))
            Text("密码、验证码与两步验证仅在 X 官方网页内完成\n原生不读取密码，Cookie 加密保存在本机")
                .font(.system(size: 13))
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
            Button(action: {
                router.requestLogin(target: kind == .home ? .homeTimeline : .explore)
            }) {
                Text("登录 X 账号")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 36)
                    .padding(.vertical, 12)
                    .background(Color.blue)
                    .cornerRadius(24)
            }
            Button("在网页内直接登录") {
                forceInlineWeb = true
            }
            .font(.system(size: 13))
            .foregroundColor(.blue)
            Spacer()
        }
        .padding(24)
    }
}
