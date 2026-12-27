import SwiftUI
import UIKit
import WebKit

/// UIViewRepresentable wrapper around an EXISTING persistent WKWebView (never creates a new WKWebView on update).
struct WebBoxView: UIViewRepresentable {
    let box: WebBox

    func makeUIView(context: Context) -> UIView {
        let container = UIView(frame: box.webView.bounds)
        container.backgroundColor = UIColor.systemBackground
        container.clipsToBounds = true
        attach(box.webView, to: container)
        Task { @MainActor in
            await WebContainerManager.shared.initialLoadIfNeeded(box: box)
        }
        return container
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        attach(box.webView, to: uiView)
    }

    private func attach(_ webView: WKWebView, to container: UIView) {
        if webView.superview !== container {
            webView.removeFromSuperview()
            webView.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(webView)
            NSLayoutConstraint.activate([
                webView.topAnchor.constraint(equalTo: container.topAnchor),
                webView.leadingAnchor.constraint(equalTo: container.leadingAnchor),
                webView.trailingAnchor.constraint(equalTo: container.trailingAnchor),
                webView.bottomAnchor.constraint(equalTo: container.bottomAnchor)
            ])
        }
    }
}

/// Hosts ImageViewerViewController inside a full-screen SwiftUI layer.
struct ImageViewerHostRepresentable: UIViewControllerRepresentable {
    let launch: ImageViewerLaunch
    let onClosed: () -> Void
    let onToast: (String) -> Void

    func makeUIViewController(context: Context) -> ImageViewerViewController {
        return ImageViewerViewController(
            items: launch.items,
            initialIndex: launch.initialIndex,
            tweetId: launch.tweetId,
            tweetUrl: launch.tweetUrl,
            onClosed: onClosed,
            onToast: onToast
        )
    }

    func updateUIViewController(_ uiViewController: ImageViewerViewController, context: Context) {}
}
