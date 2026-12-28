import UIKit
import AVFoundation
import MobileVLCKit

public final class PlayerOrientationGate {
    public static let shared = PlayerOrientationGate()
    public var allowsLandscape: Bool = false
    private init() {}
}


public final class PlayerViewController: UIViewController, VLCMediaPlayerDelegate, UIGestureRecognizerDelegate {
    let session: PlayerSession
    private var onClosed: (() -> Void)?

    private var mediaPlayer: VLCMediaPlayer
    private var refresh403Count = 0
    private var loadGeneration: Int = 0

    // UI layers per tech doc §9.4
    private let blurredPosterView = UIImageView()
    private let blurEffectView = UIVisualEffectView(effect: UIBlurEffect(style: .dark))
    private let drawableContainer = UIView()
    private let posterImageView = UIImageView()
    private let centerSpinner = UIActivityIndicatorView(style: .large)
    private let errorCard = UIView()
    private let errorLabel = UILabel()
    private let retryButton = UIButton(type: .system)
    private let errorCloseButton = UIButton(type: .system)

    private let topBar = UIView()
    private let closeButton = UIButton(type: .system)
    private let titleLabel = UILabel()
    private let subtitleLabel = UILabel()
    private let orientationButton = UIButton(type: .system)
    private let downloadButton = UIButton(type: .system)
    private let playerToastLabel = UILabel()
    private var playerToastWorkItem: DispatchWorkItem?
    private var isDownloadingCurrentFromPlayer = false
    private let videoCounterLabel = UILabel()

    private let engineBadge = UILabel()

    private let bottomBar = UIView()
    private let progressSlider = UISlider()
    private let timeLabel = UILabel()
    private let playPauseButton = UIButton(type: .system)
    private let prevButton = UIButton(type: .system)
    private let nextButton = UIButton(type: .system)
    private let speedButton = UIButton(type: .system)
    private let muteButton = UIButton(type: .system)
    private let gestureHintLabel = UILabel()

    private var hideControlsWorkItem: DispatchWorkItem?
    private let controlsAutoHideSeconds: TimeInterval = 3.5
    private var isDraggingSlider = false
    private var sizePollTimer: Timer?
    private var didStartCloseSequence = false
    private var closeFinished = false
    private var lastLoggedVLCState: Int = -999
    private var lastStateLogTime: TimeInterval = 0
    private var edgePan: UIScreenEdgePanGestureRecognizer?

    public var sessionId: String { session.sessionId }

    public init(session: PlayerSession, onClosed: @escaping () -> Void) {
        self.session = session
        self.onClosed = onClosed
        let player = VLCMediaPlayer()
        self.mediaPlayer = player
        super.init(nibName: nil, bundle: nil)
        self.modalPresentationStyle = .fullScreen
        self.isModalInPresentation = true // Disable accidental pull-down dismiss bypassing closeOnce()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    public override var supportedInterfaceOrientations: UIInterfaceOrientationMask {
        return session.landscapeMode ? [.landscapeLeft, .landscapeRight] : .portrait
    }

    public override var preferredInterfaceOrientationForPresentation: UIInterfaceOrientation {
        return session.landscapeMode ? .landscapeRight : .portrait
    }

    public override var prefersStatusBarHidden: Bool { true }
    public override var prefersHomeIndicatorAutoHidden: Bool { session.landscapeMode }

    public override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        setupViews()
        setupConstraints()
        setupGestures()

        mediaPlayer.delegate = self
        mediaPlayer.drawable = drawableContainer

        session.onStateChanged = { [weak self] in self?.renderSessionState() }
        session.onApplyLandscapeOrientation = { [weak self] landscape in
            self?.applyWindowOrientation(landscape: landscape)
        }
        session.onRequestReleaseEngine = { [weak self] in
            self?.stopEngineOnly()
        }
        session.onRequestLoadAndPlay = { [weak self] item, pos in
            self?.startLoadingItem(item, resumeMs: pos)
        }
        session.onCloseSequenceRequested = { [weak self] in
            self?.executeCloseSequence()
        }

        // Begin WebView audio pause & audio session activation
        setWebViewPlayerFlag(active: true)
        activateAudioSession()

        // Render immediately (<100ms) and load first item async
        renderSessionState()
        applyControlsVisibilityNow()
        scheduleControlsAutoHide()
        if session.closeRequested {
            DispatchQueue.main.async { [weak self] in self?.executeCloseSequence() }
            return
        }
        applyWindowOrientation(landscape: session.landscapeMode)
        if let item = session.currentItem {
            startLoadingItem(item, resumeMs: Int64(item.localTask?.lastPlayPositionMs ?? 0))
        }
    }

    public override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if session.closeRequested && !didStartCloseSequence {
            executeCloseSequence()
        }
    }

    private func setupViews() {
        blurredPosterView.contentMode = .scaleAspectFill
        blurredPosterView.isUserInteractionEnabled = false
        blurredPosterView.backgroundColor = .black
        view.addSubview(blurredPosterView)
        view.addSubview(blurEffectView)

        drawableContainer.backgroundColor = .black
        drawableContainer.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(drawableContainer)

        posterImageView.contentMode = .scaleAspectFit
        posterImageView.translatesAutoresizingMaskIntoConstraints = false
        posterImageView.isUserInteractionEnabled = false
        posterImageView.backgroundColor = .black
        view.addSubview(posterImageView)

        // Top bar
        topBar.backgroundColor = UIColor.black.withAlphaComponent(0.55)
        topBar.layer.cornerRadius = 12
        topBar.translatesAutoresizingMaskIntoConstraints = false
        topBar.accessibilityIdentifier = "xdl.player.topBar"
        view.addSubview(topBar)

        closeButton.setTitle("✕", for: .normal)
        closeButton.setTitleColor(.white, for: .normal)
        closeButton.titleLabel?.font = .systemFont(ofSize: 26, weight: .semibold)
        closeButton.backgroundColor = UIColor.black.withAlphaComponent(0.78)
        closeButton.layer.cornerRadius = 22
        closeButton.layer.borderWidth = 1.5
        closeButton.layer.borderColor = UIColor.white.withAlphaComponent(0.55).cgColor
        closeButton.accessibilityLabel = "关闭播放器"
        closeButton.accessibilityIdentifier = "xdl.player.close"
        closeButton.isHidden = false
        closeButton.isUserInteractionEnabled = true
        closeButton.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)

        titleLabel.textColor = .white
        titleLabel.font = .systemFont(ofSize: 15, weight: .semibold)
        titleLabel.numberOfLines = 1

        subtitleLabel.textColor = UIColor.white.withAlphaComponent(0.85)
        subtitleLabel.font = .systemFont(ofSize: 11)
        subtitleLabel.numberOfLines = 1

        orientationButton.setTitleColor(.white, for: .normal)
        orientationButton.titleLabel?.font = .systemFont(ofSize: 13, weight: .semibold)
        orientationButton.backgroundColor = UIColor.white.withAlphaComponent(0.2)
        orientationButton.layer.cornerRadius = 8
        orientationButton.contentEdgeInsets = UIEdgeInsets(top: 6, left: 10, bottom: 6, right: 10)
        orientationButton.addTarget(self, action: #selector(orientationTapped), for: .touchUpInside)
        orientationButton.accessibilityIdentifier = "xdl.player.orientation"
        orientationButton.accessibilityLabel = "切换横竖屏"

        downloadButton.setTitle("↓ 下载", for: .normal)
        downloadButton.setTitleColor(.white, for: .normal)
        downloadButton.titleLabel?.font = .systemFont(ofSize: 13, weight: .bold)
        downloadButton.backgroundColor = .systemBlue
        downloadButton.layer.cornerRadius = 8
        downloadButton.contentEdgeInsets = UIEdgeInsets(top: 6, left: 11, bottom: 6, right: 11)
        downloadButton.tag = 8801
        downloadButton.accessibilityIdentifier = "xdl.player.download"
        downloadButton.accessibilityLabel = "下载当前视频"
        downloadButton.addTarget(self, action: #selector(downloadCurrentTapped), for: .touchUpInside)

        videoCounterLabel.textColor = .white
        videoCounterLabel.font = .systemFont(ofSize: 13, weight: .medium)

        for v in [titleLabel, subtitleLabel, orientationButton, downloadButton, videoCounterLabel] {
            v.translatesAutoresizingMaskIntoConstraints = false
            topBar.addSubview(v)
        }

        // Engine badge
        engineBadge.textColor = UIColor.white.withAlphaComponent(0.85)
        engineBadge.font = .systemFont(ofSize: 10, weight: .medium)
        engineBadge.backgroundColor = UIColor.black.withAlphaComponent(0.45)
        engineBadge.textAlignment = .center
        engineBadge.layer.cornerRadius = 8
        engineBadge.clipsToBounds = true
        engineBadge.text = "  ⚡ \(session.engineName) · 第三方原生播放器（非网页 video）  "
        engineBadge.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(engineBadge)

        // Bottom bar
        bottomBar.backgroundColor = UIColor.black.withAlphaComponent(0.62)
        bottomBar.layer.cornerRadius = 14
        bottomBar.translatesAutoresizingMaskIntoConstraints = false
        bottomBar.accessibilityIdentifier = "xdl.player.bottomBar"
        view.addSubview(bottomBar)
        bottomBar.addSubview(progressSlider)
        bottomBar.addSubview(timeLabel)

        progressSlider.minimumValue = 0
        progressSlider.maximumValue = 1
        progressSlider.minimumTrackTintColor = .systemBlue
        progressSlider.maximumTrackTintColor = UIColor.white.withAlphaComponent(0.3)
        progressSlider.addTarget(self, action: #selector(sliderTouchDown), for: .touchDown)
        progressSlider.addTarget(self, action: #selector(sliderChanged), for: .valueChanged)
        progressSlider.addTarget(self, action: #selector(sliderTouchUp), for: [.touchUpInside, .touchUpOutside, .touchCancel])

        timeLabel.textColor = .white
        timeLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)

        func styleBtn(_ b: UIButton, title: String, action: Selector) {
            b.setTitle(title, for: .normal)
            b.setTitleColor(.white, for: .normal)
            b.setTitleColor(UIColor.white.withAlphaComponent(0.3), for: .disabled)
            b.titleLabel?.font = .systemFont(ofSize: 13, weight: .medium)
            b.backgroundColor = UIColor.white.withAlphaComponent(0.14)
            b.layer.cornerRadius = 8
            b.contentEdgeInsets = UIEdgeInsets(top: 6, left: 10, bottom: 6, right: 10)
            b.addTarget(self, action: action, for: .touchUpInside)
            b.translatesAutoresizingMaskIntoConstraints = false
            bottomBar.addSubview(b)
        }
        styleBtn(playPauseButton, title: "暂停", action: #selector(playPauseTapped))
        styleBtn(prevButton, title: "‹ 上一个", action: #selector(prevTapped))
        styleBtn(nextButton, title: "下一个 ›", action: #selector(nextTapped))
        styleBtn(speedButton, title: "1×", action: #selector(speedTapped))
        styleBtn(muteButton, title: "声音", action: #selector(muteTapped))
        timeLabel.translatesAutoresizingMaskIntoConstraints = false
        progressSlider.translatesAutoresizingMaskIntoConstraints = false

        // Center overlays
        centerSpinner.color = .white
        centerSpinner.hidesWhenStopped = true
        centerSpinner.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(centerSpinner)

        errorCard.backgroundColor = UIColor.black.withAlphaComponent(0.85)
        errorCard.layer.cornerRadius = 16
        errorCard.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(errorCard)

        errorLabel.textColor = .white
        errorLabel.font = .systemFont(ofSize: 15)
        errorLabel.numberOfLines = 0
        errorLabel.textAlignment = .center
        errorLabel.translatesAutoresizingMaskIntoConstraints = false
        errorCard.addSubview(errorLabel)

        retryButton.setTitle("重试", for: .normal)
        retryButton.backgroundColor = .systemBlue
        retryButton.setTitleColor(.white, for: .normal)
        retryButton.layer.cornerRadius = 8
        retryButton.addTarget(self, action: #selector(retryTapped), for: .touchUpInside)
        retryButton.translatesAutoresizingMaskIntoConstraints = false

        errorCloseButton.setTitle("关闭", for: .normal)
        errorCloseButton.backgroundColor = UIColor.white.withAlphaComponent(0.2)
        errorCloseButton.setTitleColor(.white, for: .normal)
        errorCloseButton.layer.cornerRadius = 8
        errorCloseButton.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)
        errorCloseButton.translatesAutoresizingMaskIntoConstraints = false

        errorCard.addSubview(retryButton)
        errorCard.addSubview(errorCloseButton)

        // Gesture hint bubble
        gestureHintLabel.textColor = .white
        gestureHintLabel.font = .boldSystemFont(ofSize: 20)
        gestureHintLabel.textAlignment = .center
        gestureHintLabel.backgroundColor = UIColor.black.withAlphaComponent(0.65)
        gestureHintLabel.layer.cornerRadius = 12
        gestureHintLabel.clipsToBounds = true
        gestureHintLabel.alpha = 0
        gestureHintLabel.isUserInteractionEnabled = false
        gestureHintLabel.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(gestureHintLabel)

        // Keep topBar above video layer and closeButton pinned ABOVE EVERYTHING (direct child of view, never auto-hidden)
        view.bringSubviewToFront(topBar)
        closeButton.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(closeButton)
        view.bringSubviewToFront(closeButton)

        playerToastLabel.textColor = .white
        playerToastLabel.font = .systemFont(ofSize: 14, weight: .medium)
        playerToastLabel.textAlignment = .center
        playerToastLabel.numberOfLines = 2
        playerToastLabel.backgroundColor = UIColor.black.withAlphaComponent(0.86)
        playerToastLabel.layer.cornerRadius = 10
        playerToastLabel.clipsToBounds = true
        playerToastLabel.alpha = 0
        playerToastLabel.isUserInteractionEnabled = false
        playerToastLabel.accessibilityIdentifier = "xdl.player.toast"
        playerToastLabel.tag = 8803
        playerToastLabel.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(playerToastLabel)
        view.bringSubviewToFront(playerToastLabel)
        view.bringSubviewToFront(closeButton)
    }

    private func setupConstraints() {
        NSLayoutConstraint.activate([
            blurredPosterView.topAnchor.constraint(equalTo: view.topAnchor),
            blurredPosterView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            blurredPosterView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            blurredPosterView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            blurEffectView.topAnchor.constraint(equalTo: view.topAnchor),
            blurEffectView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            blurEffectView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            blurEffectView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            drawableContainer.topAnchor.constraint(equalTo: view.topAnchor),
            drawableContainer.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            drawableContainer.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            drawableContainer.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            posterImageView.topAnchor.constraint(equalTo: view.topAnchor),
            posterImageView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            posterImageView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            posterImageView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            topBar.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 8),
            topBar.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 12),
            topBar.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -12),
            topBar.heightAnchor.constraint(equalToConstant: 56),

            closeButton.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 16),
            closeButton.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),
            closeButton.widthAnchor.constraint(equalToConstant: 44),
            closeButton.heightAnchor.constraint(equalToConstant: 44),

            orientationButton.trailingAnchor.constraint(equalTo: topBar.trailingAnchor, constant: -10),
            orientationButton.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),
            orientationButton.heightAnchor.constraint(equalToConstant: 36),

            downloadButton.trailingAnchor.constraint(equalTo: orientationButton.leadingAnchor, constant: -8),
            downloadButton.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),
            downloadButton.heightAnchor.constraint(equalToConstant: 36),

            titleLabel.leadingAnchor.constraint(equalTo: topBar.leadingAnchor, constant: 62),
            titleLabel.topAnchor.constraint(equalTo: topBar.topAnchor, constant: 9),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: downloadButton.leadingAnchor, constant: -8),
            subtitleLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            subtitleLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 2),
            subtitleLabel.trailingAnchor.constraint(lessThanOrEqualTo: downloadButton.leadingAnchor, constant: -8),

            videoCounterLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            videoCounterLabel.bottomAnchor.constraint(equalTo: topBar.bottomAnchor, constant: -3),
            videoCounterLabel.trailingAnchor.constraint(lessThanOrEqualTo: downloadButton.leadingAnchor, constant: -8),

            engineBadge.topAnchor.constraint(equalTo: topBar.bottomAnchor, constant: 8),
            engineBadge.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            engineBadge.heightAnchor.constraint(equalToConstant: 24),

            bottomBar.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -12),
            bottomBar.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 12),
            bottomBar.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -12),

            progressSlider.topAnchor.constraint(equalTo: bottomBar.topAnchor, constant: 10),
            progressSlider.leadingAnchor.constraint(equalTo: bottomBar.leadingAnchor, constant: 14),
            progressSlider.trailingAnchor.constraint(equalTo: bottomBar.trailingAnchor, constant: -14),

            timeLabel.centerYAnchor.constraint(equalTo: playPauseButton.centerYAnchor),
            timeLabel.leadingAnchor.constraint(equalTo: bottomBar.leadingAnchor, constant: 14),

            playPauseButton.topAnchor.constraint(equalTo: progressSlider.bottomAnchor, constant: 6),
            playPauseButton.bottomAnchor.constraint(equalTo: bottomBar.bottomAnchor, constant: -12),
            playPauseButton.leadingAnchor.constraint(equalTo: timeLabel.trailingAnchor, constant: 8),
            playPauseButton.heightAnchor.constraint(equalToConstant: 34),

            prevButton.leadingAnchor.constraint(equalTo: playPauseButton.trailingAnchor, constant: 6),
            prevButton.centerYAnchor.constraint(equalTo: playPauseButton.centerYAnchor),

            nextButton.leadingAnchor.constraint(equalTo: prevButton.trailingAnchor, constant: 6),
            nextButton.centerYAnchor.constraint(equalTo: playPauseButton.centerYAnchor),

            muteButton.trailingAnchor.constraint(equalTo: bottomBar.trailingAnchor, constant: -12),
            muteButton.centerYAnchor.constraint(equalTo: playPauseButton.centerYAnchor),

            speedButton.trailingAnchor.constraint(equalTo: muteButton.leadingAnchor, constant: -6),
            speedButton.centerYAnchor.constraint(equalTo: playPauseButton.centerYAnchor),

            centerSpinner.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            centerSpinner.centerYAnchor.constraint(equalTo: view.centerYAnchor),

            errorCard.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            errorCard.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            errorCard.widthAnchor.constraint(lessThanOrEqualToConstant: 340),
            errorLabel.topAnchor.constraint(equalTo: errorCard.topAnchor, constant: 20),
            errorLabel.leadingAnchor.constraint(equalTo: errorCard.leadingAnchor, constant: 20),
            errorLabel.trailingAnchor.constraint(equalTo: errorCard.trailingAnchor, constant: -20),

            retryButton.topAnchor.constraint(equalTo: errorLabel.bottomAnchor, constant: 16),
            retryButton.leadingAnchor.constraint(equalTo: errorCard.leadingAnchor, constant: 28),
            retryButton.bottomAnchor.constraint(equalTo: errorCard.bottomAnchor, constant: -20),
            retryButton.heightAnchor.constraint(equalToConstant: 40),

            errorCloseButton.topAnchor.constraint(equalTo: retryButton.topAnchor),
            errorCloseButton.leadingAnchor.constraint(equalTo: retryButton.trailingAnchor, constant: 16),
            errorCloseButton.trailingAnchor.constraint(equalTo: errorCard.trailingAnchor, constant: -28),
            errorCloseButton.heightAnchor.constraint(equalToConstant: 40),
            errorCloseButton.widthAnchor.constraint(equalTo: retryButton.widthAnchor),

            gestureHintLabel.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            gestureHintLabel.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            gestureHintLabel.heightAnchor.constraint(equalToConstant: 44),
            gestureHintLabel.widthAnchor.constraint(equalToConstant: 140),

            playerToastLabel.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            playerToastLabel.bottomAnchor.constraint(equalTo: bottomBar.topAnchor, constant: -14),
            playerToastLabel.leadingAnchor.constraint(greaterThanOrEqualTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 24),
            playerToastLabel.trailingAnchor.constraint(lessThanOrEqualTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -24),
            playerToastLabel.widthAnchor.constraint(greaterThanOrEqualToConstant: 180)
        ])

        // Give prev/next compact size
        [prevButton, nextButton].forEach { b in
            b.heightAnchor.constraint(equalToConstant: 34).isActive = true
        }
    }

    private func setupGestures() {
        let tap = UITapGestureRecognizer(target: self, action: #selector(singleTap))
        tap.delegate = self
        tap.cancelsTouchesInView = false
        view.addGestureRecognizer(tap)

        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(doubleTapGesture(_:)))
        doubleTap.numberOfTapsRequired = 2
        doubleTap.delegate = self
        view.addGestureRecognizer(doubleTap)
        tap.require(toFail: doubleTap)

        let pan = UIPanGestureRecognizer(target: self, action: #selector(panCloseGesture(_:)))
        pan.maximumNumberOfTouches = 1
        pan.delegate = self
        view.addGestureRecognizer(pan)

        let edge = UIScreenEdgePanGestureRecognizer(target: self, action: #selector(edgeCloseGesture(_:)))
        edge.edges = .left
        edge.maximumNumberOfTouches = 1
        edge.delegate = self
        view.addGestureRecognizer(edge)
        edgePan = edge
    }

    private var isPortraitGeometry: Bool {
        let w = view.bounds.width > 0 ? view.bounds.width : (view.window?.bounds.width ?? 390)
        let h = view.bounds.height > 0 ? view.bounds.height : (view.window?.bounds.height ?? 844)
        return h >= w
    }

    public func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        // Only single tap (for controls toggle) is sensitive to control-bar touches; double tap & pan also skip controls
        var v: UIView? = touch.view
        while let cur = v {
            if cur === closeButton || cur === retryButton || cur === errorCloseButton || cur === downloadButton || cur === orientationButton {
                return false
            }
            if cur === errorCard || (session.controlsVisible && (cur === topBar || cur === bottomBar || cur === progressSlider)) {
                return false
            }
            if cur === view { break }
            v = cur.superview
        }
        return true
    }

    public func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer is UIScreenEdgePanGestureRecognizer {
            return !didStartCloseSequence
        }
        if let p = gestureRecognizer as? UIPanGestureRecognizer {
            guard isPortraitGeometry else { return false }
            let loc = p.location(in: view)
            // Avoid hijacking bottom progress slider area or top-left close button
            let bottomBarFrame = bottomBar.frame.insetBy(dx: -10, dy: -10)
            if session.controlsVisible && !bottomBar.isHidden && bottomBarFrame.contains(loc) { return false }
            if session.controlsVisible && closeButton.frame.insetBy(dx: -12, dy: -12).contains(loc) { return false }
            let velocity = p.velocity(in: view)
            return velocity.y > 100 && abs(velocity.y) > abs(velocity.x) * 1.2
        }
        return true
    }

    private func resetPanTransform(animated: Bool) {
        if animated {
            UIView.animate(withDuration: 0.22, delay: 0, options: .curveEaseOut) {
                self.view.transform = .identity
                self.view.alpha = 1.0
            }
        } else {
            view.transform = .identity
            view.alpha = 1.0
        }
    }

    @objc private func panCloseGesture(_ g: UIPanGestureRecognizer) {
        guard !didStartCloseSequence else { return }
        let trans = g.translation(in: view)
        switch g.state {
        case .changed:
            guard isPortraitGeometry else { resetPanTransform(animated: false); return }
            let y = max(0, trans.y)
            view.transform = CGAffineTransform(translationX: 0, y: y)
            view.alpha = max(0.4, 1.0 - Double(y) / 600.0)
        case .ended:
            let vy = g.velocity(in: view).y
            if isPortraitGeometry && (trans.y > 110 || vy > 750) {
                DiagnosticsKit.shared.log("player", "下滑手势触发关闭 transY=\(Int(trans.y)) vy=\(Int(vy))")
                resetPanTransform(animated: false)
                closeOnce()
            } else {
                resetPanTransform(animated: true)
            }
        case .cancelled, .failed:
            resetPanTransform(animated: true)
        default:
            break
        }
    }

    @objc private func edgeCloseGesture(_ g: UIScreenEdgePanGestureRecognizer) {
        guard !didStartCloseSequence else { return }
        let trans = g.translation(in: view)
        switch g.state {
        case .ended:
            let vx = g.velocity(in: view).x
            if trans.x > 55 || vx > 500 {
                DiagnosticsKit.shared.log("player", "左边缘右滑触发关闭 transX=\(Int(trans.x)) vx=\(Int(vx))")
                closeOnce()
            }
        default:
            break
        }
    }

    // MARK: - Render session state

    private func renderSessionState() {
        titleLabel.text = session.currentItem?.title ?? "视频播放"
        subtitleLabel.text = session.subtitleText()
        orientationButton.setTitle(session.manualToggleButtonTitle, for: .normal)

        let multi = session.hasMultipleVideos
        prevButton.isHidden = !multi
        nextButton.isHidden = !multi
        videoCounterLabel.isHidden = !multi || session.index < 1
        if multi {
            videoCounterLabel.text = "视频 \(session.index + 1) / \(session.items.count)"
            prevButton.isEnabled = session.index > 0
            nextButton.isEnabled = session.index + 1 < session.items.count
        }
        // When multi-video row present, hide separate subtitle width text collision by keeping counter below
        videoCounterLabel.isHidden = !multi
        if multi { subtitleLabel.isHidden = false }

        switch session.phase {
        case .loading, .buffering:
            centerSpinner.startAnimating()
            errorCard.isHidden = true
            if mediaPlayer.isPlaying { posterImageView.isHidden = true } else { posterImageView.isHidden = false }
        case .playing:
            centerSpinner.stopAnimating()
            errorCard.isHidden = true
            posterImageView.isHidden = true
            playPauseButton.setTitle("暂停", for: .normal)
        case .paused:
            centerSpinner.stopAnimating()
            errorCard.isHidden = true
            playPauseButton.setTitle("播放", for: .normal)
        case .error(let msg):
            centerSpinner.stopAnimating()
            errorCard.isHidden = false
            errorLabel.text = msg
        }

        if mediaPlayer.state == .paused {
            playPauseButton.setTitle("播放", for: .normal)
        } else if mediaPlayer.state == .playing {
            playPauseButton.setTitle("暂停", for: .normal)
        }

        let dur = session.durationMs
        let pos = session.positionMs
        timeLabel.text = "\(formatTime(ms: pos)) / \(dur > 0 ? formatTime(ms: dur) : "--:--")"
        if !isDraggingSlider && dur > 0 {
            progressSlider.value = Float(min(1.0, max(0, Double(pos) / Double(dur))))
        }
        speedButton.setTitle("\(formatRate(session.rateValue))", for: .normal)
        muteButton.setTitle(session.isMuted ? "静音" : "声音", for: .normal)

        // 控制栏显隐由 setControlsVisible / 自动隐藏定时器管理；这里只做层级维护，绝不强制改回常显
        view.bringSubviewToFront(topBar)
        if !errorCard.isHidden {
            view.bringSubviewToFront(errorCard)
        }
        view.bringSubviewToFront(playerToastLabel)
        view.bringSubviewToFront(closeButton)
    }

    private func formatRate(_ r: Float) -> String {
        if r == floor(r) { return "\(Int(r))×" }
        return String(format: "%.2g×", r).replacingOccurrences(of: ".00", with: "") + ""
    }

    private func formatTime(ms: Int64) -> String {
        let totalSec = max(0, Int(ms / 1000))
        let h = totalSec / 3600
        let m = (totalSec % 3600) / 60
        let s = totalSec % 60
        if h > 0 { return String(format: "%d:%02d:%02d", h, m, s) }
        return String(format: "%02d:%02d", m, s)
    }

    private func applyControlsVisibilityNow() {
        let vis = session.controlsVisible
        for v in [topBar, bottomBar, engineBadge, closeButton] {
            v.isHidden = !vis
            v.alpha = vis ? 1.0 : 0.0
        }
        topBar.isUserInteractionEnabled = vis
        bottomBar.isUserInteractionEnabled = vis
        closeButton.isUserInteractionEnabled = vis
        view.bringSubviewToFront(topBar)
        view.bringSubviewToFront(closeButton)
        view.bringSubviewToFront(playerToastLabel)
    }

    private func setControlsVisible(_ visible: Bool, animated: Bool) {
        hideControlsWorkItem?.cancel()
        hideControlsWorkItem = nil
        session.controlsVisible = visible
        if visible {
            view.bringSubviewToFront(topBar)
            view.bringSubviewToFront(closeButton)
            view.bringSubviewToFront(playerToastLabel)
        }
        let changes = {
            for v in [self.topBar, self.bottomBar, self.engineBadge, self.closeButton] {
                v.alpha = visible ? 1.0 : 0.0
            }
        }
        let completion: (Bool) -> Void = { _ in
            guard !self.didStartCloseSequence else { return }
            if self.session.controlsVisible != visible { return } // 期间又被反向切换则忽略旧回调
            for v in [self.topBar, self.bottomBar, self.engineBadge, self.closeButton] {
                v.isHidden = !self.session.controlsVisible
            }
        }
        for v in [topBar, bottomBar, engineBadge, closeButton] {
            v.isUserInteractionEnabled = visible
            if visible { v.isHidden = false }
        }
        if animated {
            UIView.animate(withDuration: 0.2, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction], animations: changes, completion: completion)
        } else {
            changes()
            completion(true)
        }
        scheduleControlsAutoHide()
    }

    private func scheduleControlsAutoHide() {
        hideControlsWorkItem?.cancel()
        hideControlsWorkItem = nil
        // 播放中且无拖拽进度条时闲置 3.5s 自动隐藏；暂停/加载/出错时保留控制栏便于操作
        guard session.controlsVisible, !isDraggingSlider, !didStartCloseSequence, session.phase == .playing else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            guard self.session.controlsVisible, !self.isDraggingSlider, self.session.phase == .playing, !self.didStartCloseSequence else { return }
            self.setControlsVisible(false, animated: true)
        }
        hideControlsWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + controlsAutoHideSeconds, execute: work)
    }

    // MARK: - Orientation

    private func applyWindowOrientation(landscape: Bool) {
        PlayerOrientationGate.shared.allowsLandscape = landscape
        let mask: UIInterfaceOrientationMask = landscape ? [.landscapeLeft, .landscapeRight] : .portrait
        // Must invalidate supported orientations BEFORE requesting geometry update so system re-queries VC masks
        setNeedsUpdateOfSupportedInterfaceOrientations()
        parent?.setNeedsUpdateOfSupportedInterfaceOrientations()
        presentingViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
        if let root = (view.window?.rootViewController ?? activeKeyWindow()?.rootViewController) {
            root.setNeedsUpdateOfSupportedInterfaceOrientations()
        }
        UIViewController.attemptRotationToDeviceOrientation()

        guard let windowScene = view.window?.windowScene ?? activeWindowScene() else {
            DiagnosticsKit.shared.log("player", "方向切换暂缓：windowScene 尚未就绪 landscape=\(landscape)")
            return
        }
        DiagnosticsKit.shared.log("player", "申请方向切换 landscape=\(landscape) vcMask=\(supportedInterfaceOrientations.rawValue) bounds=\(Int(view.bounds.width))x\(Int(view.bounds.height))")
        windowScene.requestGeometryUpdate(.iOS(interfaceOrientations: mask)) { error in
            DiagnosticsKit.shared.log("player", "requestGeometryUpdate 失败: \(error.localizedDescription)")
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            guard let self else { return }
            let orient = self.view.window?.windowScene?.interfaceOrientation.rawValue ?? -1
            DiagnosticsKit.shared.log("player", "方向复核 windowBounds=\(Int(self.view.bounds.width))x\(Int(self.view.bounds.height)) interfaceOrientation=\(orient) landscapeMode=\(self.session.landscapeMode)")
        }
    }

    private func activeKeyWindow() -> UIWindow? {
        return activeWindowScene()?.windows.first(where: { $0.isKeyWindow }) ?? activeWindowScene()?.windows.first(where: { $0.rootViewController != nil })
    }

    private func activeWindowScene() -> UIWindowScene? {
        return UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first { $0.activationState == .foregroundActive }
    }

    // MARK: - Load & Play

    private func startLoadingItem(_ item: PlayerItem, resumeMs: Int64) {
        loadGeneration += 1
        let gen = loadGeneration
        session.phase = .loading
        session.notifyState()

        // Load poster asynchronously for blurred background & initial poster
        loadPoster(urlString: item.posterUrl)

        Task { @MainActor [weak self] in
            guard let self, gen == self.loadGeneration, !self.session.isClosing else { return }

            // 1. Local file priority (offline capable)
            if let localURL = item.localFileURL {
                self.playStreamURL(localURL, isLocal: true, resumeMs: resumeMs)
                return
            }
            if let localTask = item.localTask {
                do {
                    let url = try await StorageExporter.shared.playableFileURL(for: localTask)
                    guard gen == self.loadGeneration else { return }
                    self.playStreamURL(url, isLocal: true, resumeMs: resumeMs)
                    return
                } catch {
                    DiagnosticsKit.shared.log("player", "本地播放文件提取失败，尝试在线流: \(error.localizedDescription)")
                }
            }

            // 2. Online resolution via built-in ParseEngine (4-min cache; per-group best!)
            do {
                let bundle: ParseBundle
                if let cdn = item.directCdnUrl, !cdn.isEmpty, session.index == 0 && session.reasonText.contains("best") {
                    bundle = try await ParseEngine.shared.parse(tweetUrl: item.tweetUrl, refresh: false)
                } else {
                    bundle = try await ParseEngine.shared.parse(tweetUrl: item.tweetUrl, refresh: false)
                }
                guard gen == self.loadGeneration, !self.session.isClosing else { return }
                guard let group = bundle.group(forMediaIndex: item.videoIndex) ?? bundle.groups.first else {
                    self.session.phase = .error("未找到该视频的分组信息（第 \(item.videoIndex) 个视频）")
                    self.session.notifyState()
                    return
                }
                let preferred = self.session.currentItem?.quality ?? "best"
                guard let chosen = group.variant(forQuality: preferred) ?? group.best else {
                    self.session.phase = .error("该分组暂无可用视频直链")
                    self.session.notifyState()
                    return
                }
                // 仅更新分辨率展示，不再按宽高比触发自动横竖屏
                if let w = chosen.width, let h = chosen.height, w > 0, h > 0, self.session.items.indices.contains(self.session.index) {
                    self.session.items[self.session.index].width = w
                    self.session.items[self.session.index].height = h
                }
                self.session.notifyState()
                if let thumb = group.thumbnail, !(self.posterImageView.image != nil) {
                    self.loadPoster(urlString: thumb)
                }
                guard let streamURL = URL(string: chosen.url) else {
                    self.session.phase = .error("视频直链格式无效")
                    self.session.notifyState()
                    return
                }
                self.session.currentStreamURLString = chosen.url
                self.playStreamURL(streamURL, isLocal: false, resumeMs: resumeMs)
            } catch let pe as ParseError {
                guard gen == self.loadGeneration else { return }
                self.session.phase = .error("视频暂时无法解析：\(pe.message)")
                self.session.notifyState()
            } catch {
                guard gen == self.loadGeneration else { return }
                self.session.phase = .error("网络连接失败：\(error.localizedDescription)")
                self.session.notifyState()
            }
        }
    }

    private func playStreamURL(_ url: URL, isLocal: Bool, resumeMs: Int64) {
        stopEngineOnly()
        let media: VLCMedia
        if isLocal {
            media = VLCMedia(url: url)
        } else {
            media = VLCMedia(url: url)
            // Never send cross-site Referer to video.twimg.com
            media.addOptions([
                "network-caching": "\(AppConstants.networkCachingMs)",
                "http-user-agent": AppConstants.userAgent,
                "http-referrer": ""
            ])
        }
        mediaPlayer.media = media
        mediaPlayer.drawable = drawableContainer
        mediaPlayer.rate = session.rateValue
        session.phase = .loading
        session.notifyState()
        mediaPlayer.play()

        if resumeMs > 0 {
            // Seek once playback starts (delayed slightly so stream is ready)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
                guard let self, self.mediaPlayer.isPlaying else { return }
                self.mediaPlayer.time = VLCTime(int: Int32(clamping: resumeMs))
            }
        }
    }

    private func loadPoster(urlString: String?) {
        posterImageView.image = nil
        guard let s = urlString, let url = URL(string: s), s.hasPrefix("http") else { return }
        var req = URLRequest(url: url, timeoutInterval: 15)
        req.setValue(AppConstants.userAgent, forHTTPHeaderField: "User-Agent")
        req.setValue(nil, forHTTPHeaderField: "Referer")
        URLSession.shared.dataTask(with: req) { [weak self] data, _, _ in
            guard let data, let img = UIImage(data: data) else { return }
            Task { @MainActor [weak self] in
                self?.posterImageView.image = img
                self?.blurredPosterView.image = img
            }
        }.resume()
    }

    private func stopEngineOnly() {
        sizePollTimer?.invalidate()
        sizePollTimer = nil
        mediaPlayer.stop()
        mediaPlayer.media = nil
    }

    // MARK: - VLC delegate

    public func mediaPlayerStateChanged(_ aNotification: Notification) {
        let raw = Int(mediaPlayer.state.rawValue)
        let nowTs = Date().timeIntervalSince1970
        if raw != lastLoggedVLCState || nowTs - lastStateLogTime > 5.0 {
            lastLoggedVLCState = raw
            lastStateLogTime = nowTs
            DiagnosticsKit.shared.log("player", "VLCMediaPlayer state=\(raw) isPlaying=\(mediaPlayer.isPlaying) posMs=\(mediaPlayer.time.intValue) durMs=\(mediaPlayer.media?.length.intValue ?? 0)")
        }
        let state = mediaPlayer.state
        Task { @MainActor [weak self] in
            guard let self, !self.session.isClosing else { return }
            switch state {
            case .playing:
                self.session.phase = .playing
                UIApplication.shared.isIdleTimerDisabled = true
                self.scheduleControlsAutoHide()
                self.pollVideoSizeOnce()
            case .buffering, .opening:
                if self.session.phase != .playing { self.session.phase = .loading }
            case .paused:
                self.session.phase = .paused
                self.hideControlsWorkItem?.cancel()
                self.hideControlsWorkItem = nil
                UIApplication.shared.isIdleTimerDisabled = false
            case .ended:
                self.session.phase = .paused
                self.hideControlsWorkItem?.cancel()
                self.hideControlsWorkItem = nil
                UIApplication.shared.isIdleTimerDisabled = false
            case .error:
                self.handlePlaybackError()
            default:
                break
            }
            let durMs = self.mediaPlayer.media?.length.value?.int64Value ?? 0
            if durMs > 0 { self.session.durationMs = durMs }
            self.session.notifyState()
        }
    }

    private func handlePlaybackError() {
        let isOnline = !(session.currentItem?.isLocalSourceEquivalent ?? false)
        if isOnline && refresh403Count < AppConstants.directUrlRefreshMaxRetries {
            refresh403Count += 1
            session.phase = .loading
            session.notifyState()
            let pos = session.positionMs
            Task { @MainActor [weak self] in
                guard let self else { return }
                do {
                    let url = try await ParseEngine.shared.refreshedURL(
                        tweetUrl: self.session.currentItem?.tweetUrl ?? "",
                        mediaIndex: self.session.currentItem?.videoIndex ?? 1,
                        quality: self.session.currentItem?.quality ?? "best"
                    )
                    if let u = URL(string: url) {
                        self.playStreamURL(u, isLocal: false, resumeMs: pos)
                        return
                    }
                } catch {
                    // fall through to error state
                }
                self.session.phase = .error("视频链接已过期且刷新失败，请检查网络后重试")
                self.session.notifyState()
            }
        } else {
            session.phase = .error("播放失败：视频链接可能已过期或网络异常")
            session.notifyState()
        }
    }

    private func pollVideoSizeOnce() {
        sizePollTimer?.invalidate()
        var attempts = 0
        sizePollTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] t in
            Task { @MainActor [weak self] in
                guard let self else { t.invalidate(); return }
                attempts += 1
                let vs = self.mediaPlayer.videoSize
                if vs.width > 0, vs.height > 0 {
                    self.session.onDecoderReportedSize(width: Int(vs.width), height: Int(vs.height))
                    t.invalidate()
                    self.sizePollTimer = nil
                    return
                }
                // Also try tracks information early
                if attempts % 5 == 0, let tracks = self.mediaPlayer.media?.tracksInformation as? [[String: Any]] {
                    for tr in tracks {
                        if let w = tr["width"] as? Int, let h = tr["height"] as? Int, w > 0, h > 0 {
                            self.session.onDecoderReportedSize(width: w, height: h)
                            break
                        }
                    }
                }
                if attempts >= 20 {
                    t.invalidate()
                    self.sizePollTimer = nil
                }
            }
        }
    }

    public func mediaPlayerTimeChanged(_ aNotification: Notification) {
        let posMs = Int64(mediaPlayer.time.value?.int64Value ?? 0)
        let durMs = mediaPlayer.media?.length.value?.int64Value ?? session.durationMs
        Task { @MainActor [weak self] in
            guard let self, !self.session.isClosing else { return }
            self.session.positionMs = posMs
            if durMs > 0 { self.session.durationMs = durMs }
            self.session.notifyState()
        }
    }

    // MARK: - Controls & gestures

    @objc private func closeTapped() {
        DiagnosticsKit.shared.log("player", "用户点击 ✕ 关闭按钮")
        closeOnce()
    }

    /// Used by remote diagnostics to exercise the exact UIButton target-action path.
    public func simulateCloseButtonTap() {
        closeButton.sendActions(for: .touchUpInside)
    }

    public func simulateDownloadButtonTap() {
        downloadButton.sendActions(for: .touchUpInside)
    }

    private func showPlayerToast(_ text: String) {
        playerToastWorkItem?.cancel()
        playerToastLabel.text = "  \(text)  "
        view.bringSubviewToFront(playerToastLabel)
        view.bringSubviewToFront(closeButton)
        UIView.animate(withDuration: 0.15) { self.playerToastLabel.alpha = 1 }
        let work = DispatchWorkItem { [weak self] in
            UIView.animate(withDuration: 0.25) { self?.playerToastLabel.alpha = 0 }
        }
        playerToastWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.2, execute: work)
    }

    @objc private func downloadCurrentTapped() {
        downloadCurrentVideo()
    }

    /// Download the video currently playing in this player. Explicit user tap always starts download
    /// immediately (manual action per AC-24; does not mutate autoDownload setting or other tasks).
    public func downloadCurrentVideo() {
        guard !didStartCloseSequence, !isDownloadingCurrentFromPlayer else { return }
        guard let item = session.currentItem else {
            showPlayerToast("当前没有可下载的视频")
            return
        }
        DiagnosticsKit.shared.log("player", "播放器内点击下载按钮 tweetId=\(item.tweetId) videoIndex=\(item.videoIndex) quality=\(item.quality)")

        // Local / DB task cases
        if let lt = item.localTask ?? findMatchingLocalTask(for: item) {
            handleExistingTaskInPlayer(lt)
            return
        }
        if item.localFileURL != nil {
            showPlayerToast("当前视频已是本地文件，可在下载页保存")
            return
        }

        isDownloadingCurrentFromPlayer = true
        downloadButton.alpha = 0.6
        showPlayerToast("正在准备下载当前视频…")
        let tweetUrl = item.tweetUrl
        let videoIndex = item.videoIndex
        let preferredQuality = item.quality

        Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                self.isDownloadingCurrentFromPlayer = false
                self.downloadButton.alpha = 1.0
            }
            do {
                let bundle = try await ParseEngine.shared.parse(tweetUrl: tweetUrl, refresh: false)
                guard !self.didStartCloseSequence else { return }
                guard let group = bundle.group(forMediaIndex: videoIndex) ?? bundle.groups.first,
                      let chosen = group.variant(forQuality: preferredQuality) ?? group.best else {
                    self.showPlayerToast("未找到当前视频的可下载直链")
                    return
                }
                let tweetId = bundle.tweetId.isEmpty ? item.tweetId : bundle.tweetId
                let u = UnifiedMediaItem(
                    id: UUID().uuidString,
                    tweetId: tweetId,
                    tweetUrl: tweetUrl,
                    kind: .video,
                    videoIndex: group.mediaIndex,
                    imageIndex: nil,
                    imageMediaKey: nil,
                    mediaOrder: group.mediaIndex,
                    quality: chosen.quality,
                    qualityLabel: chosen.qualityDisplay,
                    format: "mp4",
                    width: chosen.width ?? item.width,
                    height: chosen.height ?? item.height,
                    remoteUrl: chosen.url,
                    thumbRemoteUrl: group.thumbnail ?? item.posterUrl,
                    previewUrl: group.thumbnail ?? item.posterUrl,
                    urlLarge: nil,
                    sourceKind: .selfMedia,
                    originTab: item.originTab,
                    durationSec: nil,
                    buildState: .ready,
                    inActiveQueue: false,
                    downloadedBefore: false,
                    defaultChecked: true
                )
                let activeKeys = DownloadDB.shared.activeDedupeKeys()
                guard !activeKeys.contains(u.dedupeKey) else {
                    // Another quality might be active or task paused — re-check paused tasks for this video and resume
                    let pausedNow = self.findPausedTasksInDB(forVideoIndex: videoIndex, tweetId: item.tweetId)
                    if !pausedNow.isEmpty {
                        DownloadScheduler.shared.resumeManual(ids: pausedNow)
                        self.showPlayerToast("已开始下载当前视频")
                    } else {
                        self.showPlayerToast("当前视频正在下载中")
                    }
                    return
                }
                DownloadScheduler.shared.startIfNeeded()
                let res = DownloadScheduler.shared.enqueueItems([u], sourceToast: false)
                if !res.addedTasks.isEmpty {
                    // Explicit download tap in player always starts download immediately even if autoDownload OFF
                    DownloadScheduler.shared.resumeManual(ids: res.addedTasks.map { $0.id })
                    self.showPlayerToast("已开始下载当前视频（\(chosen.qualityDisplay)）")
                } else {
                    let pausedNow = self.findPausedTasksInDB(forVideoIndex: videoIndex, tweetId: item.tweetId)
                    if !pausedNow.isEmpty {
                        DownloadScheduler.shared.resumeManual(ids: pausedNow)
                        self.showPlayerToast("已开始下载当前视频")
                    } else {
                        self.showPlayerToast("当前视频已在下载列表中")
                    }
                }
            } catch let pe as ParseError {
                self.showPlayerToast("解析失败：\(pe.message)")
            } catch {
                self.showPlayerToast("下载准备失败：\(error.localizedDescription)")
            }
        }
    }

    private func findPausedTasksInDB(forVideoIndex videoIndex: Int, tweetId: String) -> [String] {
        return DownloadDB.shared.fetchAll()
            .filter {
                $0.status == .paused && $0.tweetId == tweetId && $0.kind.isVideoLike &&
                ($0.videoIndex == videoIndex || ($0.videoIndex == nil && videoIndex == 1))
            }
            .map { $0.id }
    }

    private func findMatchingLocalTask(for item: PlayerItem) -> DownloadTask? {
        return DownloadDB.shared.fetchAll().first {
            $0.tweetId == item.tweetId && $0.kind.isVideoLike &&
            ($0.videoIndex == item.videoIndex || ($0.videoIndex == nil && item.videoIndex == 1)) &&
            $0.status != .completed
        }
    }

    private func handleExistingTaskInPlayer(_ t: DownloadTask) {
        if t.status == .paused {
            DownloadScheduler.shared.startIfNeeded()
            DownloadScheduler.shared.resumeManual(ids: [t.id])
            showPlayerToast("已开始下载当前视频")
            return
        }
        if t.status == .completed {
            if t.destType == "iosPhotos", let ref = t.destRef, !ref.isEmpty {
                showPlayerToast("当前视频已在相簿「x download」中")
            } else {
                showPlayerToast("正在保存当前视频到相簿…")
                Task { @MainActor in
                    await DownloadScheduler.shared.authorizeAndSave(id: t.id)
                    self.showPlayerToast("已保存到相簿（或在下载页查看）")
                }
            }
            return
        }
        if t.pendingSave || t.status == .pendingAuth {
            showPlayerToast("正在保存当前视频到相簿…")
            Task { @MainActor in
                await DownloadScheduler.shared.authorizeAndSave(id: t.id)
            }
            return
        }
        showPlayerToast("当前视频正在下载中，可在下载页查看进度")
    }
    @objc private func orientationTapped() {
        setControlsVisible(true, animated: false)
        session.toggleManualOrientation()
    }
    @objc private func prevTapped() {
        scheduleControlsAutoHide()
        session.previousVideo()
    }
    @objc private func nextTapped() {
        scheduleControlsAutoHide()
        session.nextVideo()
    }

    @objc private func playPauseTapped() {
        if mediaPlayer.isPlaying {
            mediaPlayer.pause()
            session.phase = .paused
        } else {
            mediaPlayer.play()
            session.phase = .playing
        }
        session.notifyState()
        scheduleControlsAutoHide()
    }

    @objc private func speedTapped() {
        let rates: [Float] = [1, 1.25, 1.5, 2, 0.75]
        let current = session.rateValue
        let nextIdx = (rates.firstIndex(of: current) ?? 0) + 1
        let next = rates[nextIdx % rates.count]
        session.rateValue = next
        mediaPlayer.rate = next
        session.notifyState()
        scheduleControlsAutoHide()
    }

    @objc private func muteTapped() {
        session.isMuted.toggle()
        // MobileVLCKit audio volume via audio property
        mediaPlayer.audio?.isMuted = session.isMuted
        session.notifyState()
        scheduleControlsAutoHide()
    }

    @objc private func sliderTouchDown() {
        isDraggingSlider = true
        hideControlsWorkItem?.cancel()
    }

    @objc private func sliderChanged() {
        let dur = session.durationMs
        if dur > 0 {
            let target = Int64(Float(dur) * progressSlider.value)
            timeLabel.text = "\(formatTime(ms: target)) / \(formatTime(ms: dur))"
        }
    }

    @objc private func sliderTouchUp() {
        isDraggingSlider = false
        let dur = session.durationMs
        if dur > 0 {
            let targetMs = Int64(Float(dur) * progressSlider.value)
            mediaPlayer.time = VLCTime(int: Int32(clamping: targetMs))
            session.positionMs = targetMs
        }
        scheduleControlsAutoHide()
    }

    @objc private func retryTapped() {
        refresh403Count = 0
        if let item = session.currentItem { startLoadingItem(item, resumeMs: 0) }
    }

    @objc private func singleTap() {
        guard !didStartCloseSequence else { return }
        // 单击画面切换控制栏显隐：隐藏时单击重新显示并重置自动隐藏倒计时
        setControlsVisible(!session.controlsVisible, animated: true)
        DiagnosticsKit.shared.log("player", "单击画面切换控制栏 controlsVisible=\(session.controlsVisible)")
    }

    @objc private func doubleTapGesture(_ g: UITapGestureRecognizer) {
        let x = g.location(in: view).x
        if x < view.bounds.width / 2 {
            mediaPlayer.jumpBackward(10)
            showGestureHint("⏪ -10s")
        } else {
            mediaPlayer.jumpForward(10)
            showGestureHint("+10s ⏩")
        }
    }

    private func showGestureHint(_ text: String) {
        gestureHintLabel.text = text
        gestureHintLabel.alpha = 1
        UIView.animate(withDuration: 0.4, delay: 0.7, options: .curveEaseOut) {
            self.gestureHintLabel.alpha = 0
        }
    }

    // MARK: - Close 7-step sequence

    public func closeOnce() {
        session.closeOnce()
    }

    private func executeCloseSequence() {
        guard !didStartCloseSequence else { return } // Idempotency lock (AC-37)
        didStartCloseSequence = true
        session.isClosing = true
        DiagnosticsKit.shared.log("player", "executeCloseSequence 开始 presenting=\(self.presentingViewController != nil) window=\(self.view.window != nil)")

        // Step 1: pause
        mediaPlayer.pause()
        hideControlsWorkItem?.cancel()
        sizePollTimer?.invalidate()
        sizePollTimer = nil

        // Step 2: release decoder & VLC media/drawable
        mediaPlayer.stop()
        mediaPlayer.media = nil
        mediaPlayer.drawable = nil

        // Step 3: persist local playback position
        if let task = session.currentItem?.localTask {
            let pos = session.positionMs > 0 ? session.positionMs : Int64(mediaPlayer.time.value?.int64Value ?? 0)
            DownloadDB.shared.updatePlayPosition(id: task.id, ms: pos)
        }

        // Step 4: restore portrait orientation gate, idle timer, audio session; clear WebView playback flag (NO resume!)
        PlayerOrientationGate.shared.allowsLandscape = false
        session.landscapeMode = false
        session.onApplyLandscapeOrientation = nil
        UIApplication.shared.isIdleTimerDisabled = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        setWebViewPlayerFlag(active: false)
        setNeedsUpdateOfSupportedInterfaceOrientations()
        presentingViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
        if let ws = view.window?.windowScene ?? activeWindowScene() {
            ws.requestGeometryUpdate(.iOS(interfaceOrientations: .portrait)) { _ in }
        }

        // Step 5 & 6: dismiss modal and ALWAYS fire completion (guarded once, with hard timeout fallback)
        let sessionRef = session
        let finishOnce = { [weak self] in
            DispatchQueue.main.async {
                sessionRef.onStateChanged = nil
                sessionRef.onApplyLandscapeOrientation = nil
                sessionRef.onRequestReleaseEngine = nil
                sessionRef.onRequestLoadAndPlay = nil
                sessionRef.onCloseSequenceRequested = nil
                guard let self, !self.closeFinished else { return }
                self.closeFinished = true
                let cb = self.onClosed
                self.onClosed = nil
                DiagnosticsKit.shared.log("player", "executeCloseSequence 完成回调触发")
                cb?()
            }
        }
        if self.presentingViewController != nil {
            self.dismiss(animated: false, completion: finishOnce)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: finishOnce)
        } else {
            self.view.removeFromSuperview()
            finishOnce()
        }
    }

    private func setWebViewPlayerFlag(active: Bool) {
        let js = ScriptPack.pauseWebVideosJS(active: active)
        for wv in WebContainerManager.shared.activeBusinessWebViewsSnapshot() {
            wv.evaluateJavaScript(js, in: nil, in: .page, completionHandler: nil)
        }
    }

    private func activateAudioSession() {
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback, options: [])
            try AVAudioSession.sharedInstance().setActive(true)
        } catch {
            DiagnosticsKit.shared.log("player", "AVAudioSession 激活失败: \(error.localizedDescription)")
        }
    }

    public override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        if !didStartCloseSequence {
            // Safety: if dismissed by system, run full cleanup anyway
            closeOnce()
        }
    }

    public override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if view.window == nil && !closeFinished {
            let sid = session.sessionId
            // Ensure modal dismissal by any external path also clears presenter & router state
            NotificationCenter.default.post(name: Notification.Name("XDLPlayerDidDisappearExternally"), object: self, userInfo: ["sessionId": sid])
        }
    }

    public override func viewWillTransition(to size: CGSize, with transitionCoordinator: UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: transitionCoordinator)
        view.transform = .identity
        view.alpha = 1.0
        transitionCoordinator.animate(alongsideTransition: nil) { [weak self] _ in
            guard let self else { return }
            DiagnosticsKit.shared.log("player", "viewWillTransition 完成 size=\(Int(size.width))x\(Int(size.height)) landscapeMode=\(self.session.landscapeMode)")
            self.applyWindowOrientation(landscape: self.session.landscapeMode && !self.didStartCloseSequence)
        }
    }
}

private extension PlayerItem {
    var isLocalSourceEquivalent: Bool { localTask != nil || localFileURL != nil }
}

/// Presents PlayerViewController as a true `.fullScreen` modal over the key window's top view controller.
/// A presented VC becomes the window's orientation decision owner, which makes auto-landscape actually rotate.
@MainActor
public final class PlayerPresenter {
    public static let shared = PlayerPresenter()

    private weak var presentedPlayer: PlayerViewController?
    private var presentingSessionId: String?
    private var retryCountForSession: [String: Int] = [:]

    public var isPresented: Bool {
        return presentedPlayer != nil && presentedPlayer?.presentingViewController != nil
    }

    private init() {
        NotificationCenter.default.addObserver(
            forName: Notification.Name("XDLPlayerDidDisappearExternally"),
            object: nil,
            queue: .main
        ) { [weak self] note in
            Task { @MainActor in
                guard let self, let vc = note.object as? PlayerViewController else { return }
                let sid = vc.sessionId
                vc.closeOnce()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                    if self.presentedPlayer === vc || self.presentingSessionId == sid {
                        self.presentedPlayer = nil
                        self.presentingSessionId = nil
                        if RouterCoordinator.shared.activePlayerSession?.sessionId == sid {
                            RouterCoordinator.shared.activePlayerSession = nil
                        }
                    }
                }
            }
        }
    }

    public func present(session: PlayerSession) {
        if session.isClosing {
            return
        }
        if let cur = presentedPlayer {
            if cur.sessionId == session.sessionId && cur.presentingViewController != nil {
                return // already presenting this exact session
            }
            // A previous player is still on screen — close it first, then present the new one on next turn
            DiagnosticsKit.shared.log("player", "存在旧播放器实例，先关闭再打开新会话")
            cur.closeOnce()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                guard let self, !session.isClosing else { return }
                guard RouterCoordinator.shared.activePlayerSession?.sessionId == session.sessionId else { return }
                self.present(session: session)
            }
            return
        }

        guard let presenter = topPresentableViewController() else {
            let n = (retryCountForSession[session.sessionId] ?? 0) + 1
            retryCountForSession[session.sessionId] = n
            if n <= 12 {
                DiagnosticsKit.shared.log("player", "暂未找到可 present 的根视图控制器，0.2s 后重试(\(n))")
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
                    guard let self, !session.isClosing else { return }
                    guard RouterCoordinator.shared.activePlayerSession?.sessionId == session.sessionId else { return }
                    self.present(session: session)
                }
            } else {
                DiagnosticsKit.shared.log("player", "放弃 present：超过重试次数（会话保留 activePlayerSession 供测试/后续关闭）")
            }
            return
        }

        retryCountForSession.removeValue(forKey: session.sessionId)
        let sid = session.sessionId
        let vc = PlayerViewController(session: session, onClosed: { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.retryCountForSession.removeValue(forKey: sid)
                if self.presentingSessionId == sid {
                    self.presentedPlayer = nil
                    self.presentingSessionId = nil
                }
                if RouterCoordinator.shared.activePlayerSession?.sessionId == sid {
                    RouterCoordinator.shared.activePlayerSession = nil
                }
                PlayerOrientationGate.shared.allowsLandscape = false
                DiagnosticsKit.shared.log("player", "PlayerPresenter 已清理会话状态并恢复竖屏门禁")
            }
        })
        vc.modalPresentationStyle = .fullScreen
        vc.modalTransitionStyle = .crossDissolve
        vc.isModalInPresentation = true
        presentedPlayer = vc
        presentingSessionId = sid

        // Never present a session that was closed while waiting for presenter availability
        if session.isClosing || session.closeRequested {
            presentedPlayer = nil
            presentingSessionId = nil
            return
        }
        // Open orientation gate BEFORE present() so preferredInterfaceOrientationForPresentation is honored immediately
        PlayerOrientationGate.shared.allowsLandscape = session.landscapeMode
        presenter.present(vc, animated: false) { [weak self, weak vc] in
            guard let self, let vc else { return }
            DiagnosticsKit.shared.log("player", "PlayerPresenter 全屏 present 完成 presentingOK=\(vc.presentingViewController != nil)")
            if session.isClosing || session.closeRequested {
                vc.closeOnce()
            }
        }
    }

    public func tapCloseButton() {
        presentedPlayer?.simulateCloseButtonTap()
    }

    public func closeCurrent() {
        presentedPlayer?.closeOnce()
    }

    public func tapDownloadButton() {
        presentedPlayer?.simulateDownloadButtonTap()
    }

    public func debugSummary() -> String {
        guard let vc = presentedPlayer else { return "no-presented-player activeSession=\(RouterCoordinator.shared.activePlayerSession?.sessionId.prefix(8) ?? "nil")" }
        let wb = vc.view.window?.bounds ?? .zero
        let vb = vc.view.bounds
        let orient = vc.view.window?.windowScene?.interfaceOrientation.rawValue ?? -1
        return "presented=\(vc.presentingViewController != nil) winBounds=\(Int(wb.width))x\(Int(wb.height)) viewBounds=\(Int(vb.width))x\(Int(vb.height)) orient=\(orient) landscapeMode=\(vc.session.landscapeMode) controlsVisible=\(vc.session.controlsVisible)"
    }

    private func topPresentableViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let activeScene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first
        guard let scene = activeScene else { return nil }
        let candidates = scene.windows.filter { $0.rootViewController != nil && !$0.isHidden }
        // Prefer keyWindow or normal-level full-screen window (skip transient text-effects / keyboard windows)
        let win = candidates.first(where: { $0.isKeyWindow && $0.windowLevel == .normal })
            ?? candidates.first(where: { $0.windowLevel == .normal })
            ?? candidates.first
        guard var vc = win?.rootViewController else { return nil }
        while let presented = vc.presentedViewController, !presented.isBeingDismissed {
            vc = presented
        }
        return vc
    }
}
