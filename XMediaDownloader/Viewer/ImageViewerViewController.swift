import UIKit
import ImageIO

/// Outer paging UIScrollView subclass: keeps its own pan delegate intact and applies 12pt edge handover rule.
final class PagingOuterScrollView: UIScrollView {
    var canOuterPanBegin: ((CGFloat) -> Bool)?
    var canBeginPagingWithTouches: (() -> Bool)?

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard let pan = gestureRecognizer as? UIPanGestureRecognizer else {
            return super.gestureRecognizerShouldBegin(gestureRecognizer)
        }
        if let canTouches = canBeginPagingWithTouches, !canTouches() { return false }
        let vx = pan.velocity(in: self).x
        let vy = pan.velocity(in: self).y
        // Only horizontal-dominant pan can page
        guard abs(vx) > abs(vy) * 0.8 else { return false }
        if let checker = canOuterPanBegin {
            return checker(vx)
        }
        return super.gestureRecognizerShouldBegin(gestureRecognizer)
    }
}

/// Zoomable page with nested UIScrollView (1x-5x) using canonical contentInset centering.
final class ZoomImagePageView: UIView, UIScrollViewDelegate {
    let scrollView = UIScrollView()
    let imageView = UIImageView()
    var currentImage: UIImage? { imageView.image }
    private var lastLayoutSize: CGSize = .zero
    private var fittedSize: CGSize = .zero

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        scrollView.delegate = self
        scrollView.minimumZoomScale = 1.0
        scrollView.maximumZoomScale = 5.0
        scrollView.bouncesZoom = true
        scrollView.showsVerticalScrollIndicator = false
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.contentInsetAdjustmentBehavior = .never
        addSubview(scrollView)

        imageView.contentMode = .scaleAspectFit
        imageView.isUserInteractionEnabled = true
        scrollView.addSubview(imageView)

        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(handleDoubleTap(_:)))
        doubleTap.numberOfTapsRequired = 2
        scrollView.addGestureRecognizer(doubleTap)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layoutSubviews() {
        super.layoutSubviews()
        scrollView.frame = bounds
        let size = bounds.size
        if size.width <= 0 || size.height <= 0 { return }
        if size != lastLayoutSize {
            lastLayoutSize = size
            fitImageToBounds()
        }
    }

    private func fitImageToBounds() {
        let w = bounds.width
        let h = bounds.height
        guard w > 0, h > 0 else { return }
        var fitW = w
        var fitH = h
        if let img = imageView.image, img.size.width > 0, img.size.height > 0 {
            let scale = min(w / img.size.width, h / img.size.height)
            fitW = img.size.width * scale
            fitH = img.size.height * scale
        }
        scrollView.zoomScale = 1.0
        imageView.transform = .identity
        // Keep zoom view origin at (0, 0); centering is handled solely by contentInset.
        // Non-zero origin + non-zero contentInset double-offsets the image to the bottom/right.
        imageView.frame = CGRect(x: 0, y: 0, width: fitW, height: fitH)
        fittedSize = CGSize(width: fitW, height: fitH)
        scrollView.contentSize = CGSize(width: fitW, height: fitH)
        updateContentInsetCentering()
        scrollView.contentOffset = CGPoint(x: -scrollView.contentInset.left, y: -scrollView.contentInset.top)
    }

    func setImage(_ image: UIImage?) {
        imageView.image = image
        if bounds.width > 0, bounds.height > 0 { fitImageToBounds() }
    }

    private func updateContentInsetCentering() {
        let xOffset = max(0, (scrollView.bounds.width - scrollView.contentSize.width) * 0.5)
        let yOffset = max(0, (scrollView.bounds.height - scrollView.contentSize.height) * 0.5)
        scrollView.contentInset = UIEdgeInsets(top: yOffset, left: xOffset, bottom: yOffset, right: xOffset)
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { imageView }

    func scrollViewDidZoom(_ scrollView: UIScrollView) {
        updateContentInsetCentering()
    }

    @objc private func handleDoubleTap(_ g: UITapGestureRecognizer) {
        if scrollView.zoomScale > 1.01 {
            scrollView.setZoomScale(1.0, animated: true)
        } else {
            let tapPoint = g.location(in: imageView)
            let targetScale: CGFloat = 2.5
            let w = scrollView.bounds.width / targetScale
            let h = scrollView.bounds.height / targetScale
            let rect = CGRect(x: tapPoint.x - w / 2, y: tapPoint.y - h / 2, width: w, height: h)
            scrollView.zoom(to: rect, animated: true)
        }
    }

    func resetZoom() {
        scrollView.setZoomScale(1.0, animated: false)
        if bounds.width > 0 { fitImageToBounds() }
    }
}

public final class ImageViewerViewController: UIViewController, UIScrollViewDelegate, UIGestureRecognizerDelegate {
    private let items: [ImageSequenceItem]
    private let tweetId: String
    private let tweetUrl: String
    private let onClosed: () -> Void
    private let onToast: (String) -> Void

    private var currentIndex: Int
    private let outerScrollView = PagingOuterScrollView()
    private var pages: [ZoomImagePageView] = []
    private var imageCache: [Int: UIImage] = [:]
    private var loadingIndices: Set<Int> = []

    private let topCloseButton = UIButton(type: .system)
    private let downloadButton = UIButton(type: .system)
    private let pageLabel = UILabel()
    private let dotsStack = UIStackView()
    private let topBarContainer = UIView()
    private let bottomBarContainer = UIView()
    private var isPullClosing = false
    private var initialPanLocation: CGPoint = .zero

    public init(
        items: [ImageSequenceItem],
        initialIndex: Int,
        tweetId: String,
        tweetUrl: String,
        onClosed: @escaping () -> Void,
        onToast: @escaping (String) -> Void
    ) {
        self.items = items
        self.currentIndex = max(0, min(initialIndex, max(0, items.count - 1)))
        self.tweetId = tweetId
        self.tweetUrl = tweetUrl
        self.onClosed = onClosed
        self.onToast = onToast
        super.init(nibName: nil, bundle: nil)
        self.modalPresentationStyle = .fullScreen
        self.isModalInPresentation = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    public override var supportedInterfaceOrientations: UIInterfaceOrientationMask { .portrait }
    public override var prefersStatusBarHidden: Bool { true }

    public override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black

        outerScrollView.isPagingEnabled = true
        outerScrollView.isDirectionalLockEnabled = true
        outerScrollView.showsHorizontalScrollIndicator = false
        outerScrollView.showsVerticalScrollIndicator = false
        outerScrollView.bounces = true
        outerScrollView.alwaysBounceHorizontal = items.count > 1
        outerScrollView.contentInsetAdjustmentBehavior = .never
        outerScrollView.delegate = self
        view.addSubview(outerScrollView)

        outerScrollView.canOuterPanBegin = { [weak self] vx in
            guard let self else { return true }
            let activePage = self.pages.indices.contains(self.currentIndex) ? self.pages[self.currentIndex] : nil
            let scale = activePage?.scrollView.zoomScale ?? 1.0
            guard scale > 1.0 else { return true }
            guard let sc = activePage?.scrollView else { return true }
            let maxOffsetX = max(0, sc.contentSize.width - sc.bounds.width)
            // 12pt edge tolerance before outer paging takes over (tech doc §10.1.3)
            if vx < 0 { return sc.contentOffset.x >= maxOffsetX - 12 }
            if vx > 0 { return sc.contentOffset.x <= 12 }
            return false
        }
        outerScrollView.canBeginPagingWithTouches = { [weak self] in
            // While pinching (>=2 touches on inner scroll) lock outer paging
            guard let self, self.pages.indices.contains(self.currentIndex) else { return true }
            let innerPanTouches = self.pages[self.currentIndex].scrollView.panGestureRecognizer.numberOfTouches
            let innerPinchTouches = self.pages[self.currentIndex].scrollView.pinchGestureRecognizer?.numberOfTouches ?? 0
            return max(innerPanTouches, innerPinchTouches) < 2
        }

        buildPages()
        buildChrome()

        // Position outer scroll to initial index before first draw
        view.setNeedsLayout()
        view.layoutIfNeeded()
        outerScrollView.contentOffset = CGPoint(x: CGFloat(currentIndex) * outerScrollView.bounds.width, y: 0)
        updateChrome()
        loadImageProgressively(for: currentIndex)
        prefetchAdjacent(currentIndex)
    }

    public override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        outerScrollView.frame = view.bounds
        outerScrollView.contentSize = CGSize(width: view.bounds.width * CGFloat(max(1, pages.count)), height: view.bounds.height)
        for (i, p) in pages.enumerated() {
            p.frame = CGRect(x: CGFloat(i) * view.bounds.width, y: 0, width: view.bounds.width, height: view.bounds.height)
        }
        if !isPullClosing {
            outerScrollView.contentOffset = CGPoint(x: CGFloat(currentIndex) * view.bounds.width, y: 0)
        }
    }

    private func buildPages() {
        for _ in items {
            let page = ZoomImagePageView()
            outerScrollView.addSubview(page)
            pages.append(page)
        }
    }

    private func buildChrome() {
        // Top buttons use high zIndex and are NEVER inside gesture view transforms that block touches
        topBarContainer.isUserInteractionEnabled = true
        topBarContainer.backgroundColor = UIColor.black.withAlphaComponent(0.35)
        view.addSubview(topBarContainer)

        topCloseButton.setTitle("✕", for: .normal)
        topCloseButton.setTitleColor(.white, for: .normal)
        topCloseButton.titleLabel?.font = .systemFont(ofSize: 28, weight: .semibold)
        topCloseButton.backgroundColor = UIColor.black.withAlphaComponent(0.45)
        topCloseButton.layer.cornerRadius = 22
        topCloseButton.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)
        view.addSubview(topCloseButton)

        downloadButton.setTitle("↓", for: .normal)
        downloadButton.setTitleColor(.white, for: .normal)
        downloadButton.titleLabel?.font = .systemFont(ofSize: 26, weight: .bold)
        downloadButton.backgroundColor = UIColor.black.withAlphaComponent(0.45)
        downloadButton.layer.cornerRadius = 22
        downloadButton.addTarget(self, action: #selector(downloadCurrentTapped), for: .touchUpInside)
        downloadButton.accessibilityLabel = "下载当前原图"
        view.addSubview(downloadButton)

        bottomBarContainer.backgroundColor = UIColor.black.withAlphaComponent(0.35)
        view.addSubview(bottomBarContainer)

        pageLabel.textColor = .white
        pageLabel.font = .systemFont(ofSize: 15, weight: .semibold)
        pageLabel.textAlignment = .center
        view.addSubview(pageLabel)

        dotsStack.axis = .horizontal
        dotsStack.spacing = 6
        dotsStack.alignment = .center
        dotsStack.distribution = .equalCentering
        view.addSubview(dotsStack)

        let pullPan = UIPanGestureRecognizer(target: self, action: #selector(handlePullClosePan(_:)))
        pullPan.maximumNumberOfTouches = 1
        pullPan.delegate = self
        view.addGestureRecognizer(pullPan)
        pullPan.cancelsTouchesInView = false

        // Single tap toggles subtle chrome visibility (not covering close button z-order)
        let tap = UITapGestureRecognizer(target: self, action: #selector(toggleBars))
        tap.numberOfTapsRequired = 1
        tap.delegate = self
        view.addGestureRecognizer(tap)

        bringChromeToFront()
    }

    private func bringChromeToFront() {
        view.bringSubviewToFront(topCloseButton)
        view.bringSubviewToFront(downloadButton)
        view.bringSubviewToFront(pageLabel)
        view.bringSubviewToFront(dotsStack)
        view.bringSubviewToFront(bottomBarContainer)
        view.bringSubviewToFront(pageLabel)
        view.bringSubviewToFront(dotsStack)
    }

    public override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        let top = view.safeAreaInsets.top
        let bottom = view.safeAreaInsets.bottom
        topCloseButton.frame = CGRect(x: 14, y: top + 8, width: 44, height: 44)
        downloadButton.frame = CGRect(x: view.bounds.width - 14 - 44, y: top + 8, width: 44, height: 44)
        pageLabel.frame = CGRect(x: view.bounds.width / 2 - 60, y: top + 8, width: 120, height: 44)
        dotsStack.frame = CGRect(x: view.bounds.width / 2 - 80, y: view.bounds.height - bottom - 36, width: 160, height: 20)
        bottomBarContainer.frame = CGRect(x: 0, y: view.bounds.height - bottom - 62, width: view.bounds.width, height: bottom + 62)
        topBarContainer.frame = CGRect(x: 0, y: 0, width: view.bounds.width, height: top + 60)
        bringChromeToFront()
    }

    private func updateChrome() {
        let multi = items.count > 1
        pageLabel.isHidden = !multi
        dotsStack.isHidden = !multi
        pageLabel.text = "\(currentIndex + 1) / \(max(1, items.count))"

        dotsStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for i in 0..<items.count {
            let d = UIView()
            d.widthAnchor.constraint(equalToConstant: 6).isActive = true
            d.heightAnchor.constraint(equalToConstant: 6).isActive = true
            d.layer.cornerRadius = 3
            d.backgroundColor = i == currentIndex ? .white : UIColor.white.withAlphaComponent(0.35)
            dotsStack.addArrangedSubview(d)
        }
        bringChromeToFront()
    }

    @objc private func toggleBars() {
        // Keep close & download buttons ALWAYS visible; only dim pageLabel/dots on single tap
        let newAlpha: CGFloat = pageLabel.alpha < 0.5 ? 1.0 : 0.25
        pageLabel.alpha = newAlpha
        dotsStack.alpha = newAlpha
        bringChromeToFront()
    }

    // MARK: - Gesture arbitration (12pt edge tolerance per tech doc §10.1.3)

    public func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer is UITapGestureRecognizer { return true }

        let activePage = pages.indices.contains(currentIndex) ? pages[currentIndex] : nil
        let scale = activePage?.scrollView.zoomScale ?? 1.0

        if gestureRecognizer is UIPanGestureRecognizer {
            // Pull-down-to-close gesture: only when scale == 1 and vertical pull dominates
            guard scale <= 1.01 else { return false }
            let p = gestureRecognizer as! UIPanGestureRecognizer
            let v = p.velocity(in: view)
            return v.y > 100 && abs(v.y) > abs(v.x) * 1.5
        }
        return true
    }

    @objc private func handlePullClosePan(_ g: UIPanGestureRecognizer) {
        let currentScale = pages.indices.contains(currentIndex) ? pages[currentIndex].scrollView.zoomScale : 1.0
        guard currentScale <= 1.05 else {
            view.transform = .identity
            return
        }
        let trans = g.translation(in: view)
        switch g.state {
        case .began:
            isPullClosing = true
            initialPanLocation = trans
        case .changed:
            let dy = max(0, trans.y)
            view.transform = CGAffineTransform(translationX: 0, y: dy)
            view.backgroundColor = UIColor.black.withAlphaComponent(max(0.3, 1.0 - Double(dy) / 500.0))
            bringChromeToFront()
        case .ended:
            let vy = g.velocity(in: view).y
            if trans.y > 120 || vy > 800 {
                closeViewer()
            } else {
                UIView.animate(withDuration: 0.22, animations: {
                    self.view.transform = .identity
                    self.view.backgroundColor = .black
                }) { _ in self.isPullClosing = false }
            }
        default:
            UIView.animate(withDuration: 0.2, animations: {
                self.view.transform = .identity
                self.view.backgroundColor = .black
            }) { _ in self.isPullClosing = false }
        }
    }

    public func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        outerScrollView.isScrollEnabled = true
    }

    public func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        let w = max(1, outerScrollView.bounds.width)
        let idx = Int(round(outerScrollView.contentOffset.x / w))
        if idx != currentIndex, pages.indices.contains(idx) {
            // Reset previous page zoom when switching page
            pages[currentIndex].resetZoom()
            currentIndex = idx
            updateChrome()
            loadImageProgressively(for: currentIndex)
            prefetchAdjacent(currentIndex)
            bringChromeToFront()
        }
    }

    public func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        if !decelerate {
            scrollViewDidEndDecelerating(scrollView)
        }
    }

    // MARK: - Progressive image loading + downsampled decoding (no OOM)

    private func loadImageProgressively(for index: Int) {
        guard items.indices.contains(index) else { return }
        let page = pages[index]
        let item = items[index]

        // 1. Instant local/preview display (no black screen)
        if let cached = imageCache[index] {
            page.setImage(cached)
        } else if let localPath = item.localFilePath, let localImg = downsampleImage(data: nil, filePath: localPath) {
            page.setImage(localImg)
        } else {
            loadFromURL(item.previewUrl) { [weak self] img in
                guard let self, index < self.pages.count, self.pageIndexMatches(index, page: page) else { return }
                if page.currentImage == nil { page.setImage(img) }
            }
        }

        // 2. High-resolution large (or local) replacement with downsampled decode
        let target = item.localFilePath ?? item.urlLarge
        if let localPath = item.localFilePath, let full = downsampleImage(data: nil, filePath: localPath) {
            page.setImage(full)
            return
        }

        if loadingIndices.contains(index) { return }
        loadingIndices.insert(index)
        loadFromURL(target) { [weak self] img in
            guard let self else { return }
            self.loadingIndices.remove(index)
            guard let img, self.pages.indices.contains(index) else { return }
            self.imageCache[index] = img
            if self.pageIndexMatches(index, page: self.pages[index]) || self.currentIndex == index {
                self.pages[index].setImage(img)
            }
        }
    }

    private func pageIndexMatches(_ index: Int, page: ZoomImagePageView) -> Bool {
        return pages.indices.contains(index) && pages[index] === page
    }

    private func prefetchAdjacent(_ index: Int) {
        for neighbor in [index - 1, index + 1] where items.indices.contains(neighbor) {
            if imageCache[neighbor] == nil {
                loadFromURL(items[neighbor].urlLarge) { [weak self] img in
                    if let img { self?.imageCache[neighbor] = img }
                }
            }
        }
    }

    private func loadFromURL(_ urlString: String, completion: @escaping (UIImage?) -> Void) {
        guard let url = URL(string: urlString), urlString.hasPrefix("http") else {
            completion(nil)
            return
        }
        var req = URLRequest(url: url, timeoutInterval: 30)
        req.setValue(AppConstants.userAgent, forHTTPHeaderField: "User-Agent")
        req.setValue(nil, forHTTPHeaderField: "Referer")
        URLSession.shared.dataTask(with: req) { data, _, _ in
            guard let data else { completion(nil); return }
            let target = AppConstants.imageViewerDecodeTargetLongSide
            let img = ImageViewerViewController.downsample(data: data, maxPixel: target)
            DispatchQueue.main.async { completion(img) }
        }.resume()
    }

    private func downsampleImage(data: Data?, filePath: String?) -> UIImage? {
        let maxPixel = AppConstants.imageViewerDecodeTargetLongSide
        if let path = filePath, let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil) {
            return ImageViewerViewController.thumbnailFromSource(src, maxPixel: maxPixel)
        }
        if let data, let src = CGImageSourceCreateWithData(data as CFData, nil) {
            return ImageViewerViewController.thumbnailFromSource(src, maxPixel: maxPixel)
        }
        return nil
    }

    static func downsample(data: Data, maxPixel: Int) -> UIImage? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return thumbnailFromSource(src, maxPixel: maxPixel)
    }

    private static func thumbnailFromSource(_ src: CGImageSource, maxPixel: Int) -> UIImage? {
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
        return UIImage(cgImage: cg)
    }

    // MARK: - Actions

    @objc private func closeTapped() {
        closeViewer()
    }

    @objc private func downloadCurrentTapped() {
        guard items.indices.contains(currentIndex) else { return }
        let cur = items[currentIndex]
        // Check if already in active queue first for crisp toast
        let activeKeys = DownloadDB.shared.activeDedupeKeys()
        let key = UnifiedMediaItem.makeDedupeKey(tweetId: tweetId, kind: .image, videoIndex: nil, imageMediaKey: cur.imageMediaKey, quality: "orig")
        if activeKeys.contains(key) {
            onToast("该图片已在下载队列中")
            return
        }

        // Independent single-image batch -> FileNamer produces twitter_<id>_orig_<yyyyMMdd_HHmmss>.<ext> (no img index)
        let u = UnifiedMediaItem(
            id: UUID().uuidString,
            tweetId: tweetId,
            tweetUrl: tweetUrl,
            kind: .image,
            videoIndex: nil,
            imageIndex: 1,
            imageMediaKey: cur.imageMediaKey.isEmpty ? nil : cur.imageMediaKey,
            mediaOrder: 1,
            quality: "orig",
            qualityLabel: "原图",
            format: cur.urlOrig.contains("format=png") ? "png" : "jpg",
            width: 0,
            height: 0,
            remoteUrl: cur.urlOrig,
            thumbRemoteUrl: cur.previewUrl,
            previewUrl: cur.previewUrl,
            urlLarge: cur.urlLarge,
            sourceKind: .selfMedia,
            originTab: "viewer",
            durationSec: nil,
            buildState: .ready,
            inActiveQueue: false,
            downloadedBefore: false,
            defaultChecked: true
        )
        let result = DownloadScheduler.shared.enqueueItems([u], sourceToast: false)
        if result.addedTasks.isEmpty {
            onToast("该图片已在下载队列中")
        } else if result.autoDownloadApplied {
            onToast("已开始下载当前图片")
        } else {
            onToast("已加入下载队列（暂停中）")
        }
        // Do NOT close viewer, do NOT change page index, do NOT touch WebView (AC-35)
    }

    private func closeViewer() {
        imageCache.removeAll()
        let finish: () -> Void = { [weak self] in self?.onClosed() }
        if self.presentingViewController != nil {
            dismiss(animated: false, completion: finish)
        } else {
            finish()
        }
    }
}
