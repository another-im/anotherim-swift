import AVFoundation
import SwiftUI
import UIKit

struct PhotoViewerItem: Equatable, Sendable {
    let message: TackyMessage
    let attachment: TackyAttachment
    /// a 1:1 chat's peer, named as the chat names them; nil in a room, where each message says its nick
    let peerName: String?

    var id: String { "\(message.timestamp):\(attachment.url)" }

    var sender: String {
        if message.isOutgoing { return String(localized: .chatMessageYou) }
        return peerName ?? (message.nick.isEmpty ? message.fromJID : message.nick)
    }

    /// the message's words, unless they are only the file's address
    var caption: String? {
        let words = message.body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty, words != attachment.url, words != attachment.httpsURL?.absoluteString else { return nil }
        return words
    }

    static func shows(_ attachment: TackyAttachment) -> Bool {
        attachment.isImage && !attachment.isSticker && !attachment.url.isEmpty && attachment.unreadable.isEmpty
    }
}

/// the chat's pictures, oldest first, read around the opened one and further back on demand
@MainActor
final class PhotoViewerSource {
    private static let pageSize = 60
    private static let maximumPagesToFind = 5

    private(set) var items: [PhotoViewerItem]
    private let api: TackyAPI
    private let owner: BareJID
    private let chat: String
    private var before: Int64?
    private var hasOlder = true
    private var isLoading = true

    init(opened: PhotoViewerItem, api: TackyAPI, owner: BareJID, chat: String) {
        items = [opened]
        self.api = api
        self.owner = owner
        self.chat = chat
    }

    func index(of id: String) -> Int? {
        items.firstIndex { $0.id == id }
    }

    /// pages from the newest down to the opened picture, so newer ones are there too
    func loadAround() async {
        defer { isLoading = false }
        guard let opened = items.first else { return }
        var found: [PhotoViewerItem] = []
        var cursor: Int64?
        for _ in 0 ..< Self.maximumPagesToFind {
            guard let page = await page(before: cursor) else { return }
            found.append(contentsOf: page.items)
            cursor = page.before
            if found.contains(where: { $0.id == opened.id }) {
                items = found.reversed()
                before = cursor
                hasOlder = page.hasMore
                return
            }
            guard page.hasMore else { break }
        }
        before = opened.message.timestamp
        await prependOlder()
    }

    func loadOlder() async {
        guard hasOlder, !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        await prependOlder()
    }

    private func prependOlder() async {
        guard let page = await page(before: before) else {
            hasOlder = false
            return
        }
        before = page.before
        hasOlder = page.hasMore
        let known = Set(items.map(\.id))
        items.insert(contentsOf: page.items.filter { !known.contains($0.id) }.reversed(), at: 0)
    }

    private struct Page {
        let items: [PhotoViewerItem]
        let before: Int64?
        let hasMore: Bool
    }

    private func page(before: Int64?) async -> Page? {
        guard let rows = try? await api.messageMedia(owner.rawValue, chat: chat, kind: "media", limit: Self.pageSize, before: before) else {
            return nil
        }
        let pictures = rows.filter { !$0.retracted }.flatMap { message in
            message.attachments.filter(PhotoViewerItem.shows).reversed().map { PhotoViewerItem(message: message, attachment: $0, peerName: items.first?.peerName) }
        }
        return Page(items: pictures, before: rows.last?.timestamp, hasMore: rows.count >= Self.pageSize)
    }
}

/// the bubble the picture grows from and goes back to
struct PhotoViewerOrigin {
    let frame: CGRect
    let cornerRadius: CGFloat
    let image: UIImage?
    let setHidden: @MainActor (Bool) -> Void
}

@MainActor
final class PhotoViewerController: UIViewController {
    private let source: PhotoViewerSource
    private let attachments: AttachmentService
    private let owner: BareJID
    private let chat: BareJID
    private let maxPixelSize: Int
    /// the other pictures load by themselves under the bubbles' autofetch rule, a contact's chat only
    private let isContact: Bool
    private let pager = UIPageViewController(
        transitionStyle: .scroll,
        navigationOrientation: .horizontal,
        options: [.interPageSpacing: 40]
    )
    private let closeButton = UIButton(type: .system)
    private var controlsHidden = false
    private let origin: PhotoViewerOrigin?
    private let openedID: String?
    private var isClosing = false
    private var hasAppeared = false
    private let titleBar = UIHostingController(rootView: PhotoViewerTitle(item: nil))
    private let footer = UIHostingController(rootView: PhotoViewerFooter.empty)
    private let showInChat: ((Int64) -> Void)?
    private var afterClose: (() -> Void)?
    private var notice: String?

    init(
        source: PhotoViewerSource,
        origin: PhotoViewerOrigin?,
        showInChat: ((Int64) -> Void)?,
        attachments: AttachmentService,
        owner: BareJID,
        chat: BareJID,
        maxPixelSize: Int,
        isContact: Bool
    ) {
        self.source = source
        self.origin = origin
        self.showInChat = showInChat
        openedID = source.items.first?.id
        self.attachments = attachments
        self.owner = owner
        self.chat = chat
        self.maxPixelSize = maxPixelSize
        self.isContact = isContact
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .overFullScreen
        modalPresentationCapturesStatusBarAppearance = true
        overrideUserInterfaceStyle = .dark
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    static func present(
        _ opened: PhotoViewerItem,
        origin: PhotoViewerOrigin? = nil,
        showInChat: ((Int64) -> Void)? = nil,
        chat: String,
        owner: BareJID,
        env: AppEnvironment,
        isContact: Bool = false
    ) {
        guard let api = try? env.xmppRuntime().api,
              let attachments = try? env.attachmentService(),
              let chatJID = try? BareJID(chat: chat),
              let presenter = foregroundPresenter()
        else {
            return
        }
        let source = PhotoViewerSource(opened: opened, api: api, owner: owner, chat: chat)
        let screen = presenter.view.window?.windowScene?.screen.nativeBounds.size ?? .zero
        // twice the screen's longest side keeps a zoomed picture sharp, within
        // what a phone holds for three pages
        let maxPixelSize = min(4096, max(2048, Int(max(screen.width, screen.height)) * 2))
        let viewer = PhotoViewerController(
            source: source,
            origin: origin,
            showInChat: showInChat,
            attachments: attachments,
            owner: owner,
            chat: chatJID,
            maxPixelSize: maxPixelSize,
            isContact: isContact
        )
        presenter.present(viewer, animated: false)
    }

    override var prefersStatusBarHidden: Bool { controlsHidden }
    override var preferredStatusBarStyle: UIStatusBarStyle { .lightContent }
    override var canBecomeFirstResponder: Bool { true }

    override var keyCommands: [UIKeyCommand]? {
        [
            UIKeyCommand(input: UIKeyCommand.inputEscape, modifierFlags: [], action: #selector(close)),
            UIKeyCommand(input: UIKeyCommand.inputLeftArrow, modifierFlags: [], action: #selector(showOlder)),
            UIKeyCommand(input: UIKeyCommand.inputRightArrow, modifierFlags: [], action: #selector(showNewer))
        ].map {
            $0.wantsPriorityOverSystemBehavior = true
            return $0
        }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear

        addChild(pager)
        pager.view.frame = view.bounds
        pager.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(pager.view)
        pager.didMove(toParent: self)
        pager.dataSource = self
        pager.delegate = self
        if let opened = source.items.first {
            pager.setViewControllers([page(for: opened)], direction: .forward, animated: false)
        }

        var configuration = UIButton.Configuration.plain()
        configuration.image = UIImage(systemName: "xmark", withConfiguration: UIImage.SymbolConfiguration(textStyle: .title3))
        configuration.baseForegroundColor = .white
        closeButton.configuration = configuration
        closeButton.accessibilityLabel = String(localized: "Main.info.close", defaultValue: "Close")
        closeButton.addTarget(self, action: #selector(close), for: .primaryActionTriggered)
        for bar in [titleBar, footer] {
            addChild(bar)
            bar.view.backgroundColor = .clear
            bar.view.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(bar.view)
            bar.didMove(toParent: self)
        }
        titleBar.sizingOptions = .intrinsicContentSize
        footer.sizingOptions = .intrinsicContentSize
        titleBar.view.isUserInteractionEnabled = false
        NSLayoutConstraint.activate([
            titleBar.view.topAnchor.constraint(equalTo: view.topAnchor),
            titleBar.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            titleBar.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            footer.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            footer.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            footer.view.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        ])
        updateChrome()

        closeButton.isHidden = SharedStyle.isMac
        closeButton.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(closeButton)
        NSLayoutConstraint.activate([
            closeButton.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: SharedStyle.Space.x8),
            closeButton.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: SharedStyle.Space.x8),
            closeButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 44),
            closeButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 44)
        ])

        let pan = UIPanGestureRecognizer(target: self, action: #selector(dragged(_:)))
        pan.delegate = self
        view.addGestureRecognizer(pan)
        pager.view.subviews.compactMap { $0 as? UIScrollView }.first?.panGestureRecognizer.require(toFail: pan)

        pager.view.alpha = 0
        setChromeAlpha(0)

        Task {
            await source.loadAround()
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        becomeFirstResponder()
        appear()
    }

    // MARK: - Coming and going

    private func appear() {
        guard !hasAppeared else { return }
        hasAppeared = true
        Task {
            await current?.measure()
            fly()
        }
    }

    private func fly() {
        view.layoutIfNeeded()
        let shown = { [self] in
            view.backgroundColor = .black
            setChromeAlpha(1)
        }
        guard let origin, let image = origin.image ?? current?.picture, !UIAccessibility.isReduceMotionEnabled else {
            UIView.animate(withDuration: SharedStyle.Motion.standard) {
                shown()
                self.pager.view.alpha = 1
            }
            return
        }
        let flight = flyingPicture(image, frame: view.convert(origin.frame, from: nil), cornerRadius: origin.cornerRadius)
        origin.setHidden(true)
        UIView.animate(withDuration: SharedStyle.Motion.slow, delay: 0, usingSpringWithDamping: 0.9, initialSpringVelocity: 0) {
            flight.frame = self.current?.restingFrame(in: self.view) ?? AVMakeRect(aspectRatio: image.size, insideRect: self.view.bounds)
            flight.layer.cornerRadius = 0
            shown()
        } completion: { _ in
            self.pager.view.alpha = 1
            flight.removeFromSuperview()
        }
    }

    @objc private func close() {
        guard !isClosing else { return }
        isClosing = true
        let backToBubble = current?.item.id == openedID && !UIAccessibility.isReduceMotionEnabled
        guard let origin, backToBubble, let current, let shown = current.shownPicture(in: view) else {
            UIView.animate(withDuration: SharedStyle.Motion.standard) {
                self.view.alpha = 0
            } completion: { _ in
                self.finish()
            }
            return
        }
        let flight = flyingPicture(shown.image, frame: shown.frame, cornerRadius: 0)
        pager.view.alpha = 0
        UIView.animate(withDuration: SharedStyle.Motion.slow, delay: 0, usingSpringWithDamping: 0.9, initialSpringVelocity: 0) {
            flight.frame = self.view.convert(origin.frame, from: nil)
            flight.layer.cornerRadius = origin.cornerRadius
            self.view.backgroundColor = .clear
            self.setChromeAlpha(0)
        } completion: { _ in
            self.finish()
        }
    }

    private func finish() {
        origin?.setHidden(false)
        let afterClose = afterClose
        dismiss(animated: false, completion: afterClose)
    }

    private func flyingPicture(_ image: UIImage, frame: CGRect, cornerRadius: CGFloat) -> UIImageView {
        let flight = UIImageView(image: image)
        flight.contentMode = .scaleAspectFill
        flight.clipsToBounds = true
        flight.layer.cornerRadius = cornerRadius
        flight.frame = frame
        view.insertSubview(flight, belowSubview: titleBar.view)
        return flight
    }

    @objc private func showOlder() {
        guard let current, let older = pageViewController(pager, viewControllerBefore: current) else { return }
        pager.setViewControllers([older], direction: .reverse, animated: true)
    }

    @objc private func showNewer() {
        guard let current, let newer = pageViewController(pager, viewControllerAfter: current) else { return }
        pager.setViewControllers([newer], direction: .forward, animated: true)
    }

    private var current: PhotoViewerPage? {
        pager.viewControllers?.first as? PhotoViewerPage
    }

    private func page(for item: PhotoViewerItem) -> PhotoViewerPage {
        let page = PhotoViewerPage(
            item: item, attachments: attachments, owner: owner, chat: chat, maxPixelSize: maxPixelSize,
            asked: item.id == openedID, isContact: isContact
        )
        // on the mac a click on the picture closes it, as in telegram desktop; no cross
        page.onTap = { [weak self] in SharedStyle.isMac ? self?.close() : self?.toggleControls() }
        page.onLoaded = { [weak self, weak page] in
            guard let self, page === self.current else { return }
            updateChrome()
        }
        return page
    }

    private func toggleControls() {
        controlsHidden.toggle()
        UIView.animate(withDuration: SharedStyle.Motion.standard) {
            self.setChromeAlpha(self.controlsHidden ? 0 : 1)
            self.setNeedsStatusBarAppearanceUpdate()
        }
    }

    private static func foregroundPresenter() -> UIViewController? {
        let scene = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }
        guard var presenter = scene?.windows.first(where: \.isKeyWindow)?.rootViewController else { return nil }
        while let presented = presenter.presentedViewController {
            presenter = presented
        }
        return presenter
    }
}

extension PhotoViewerController {
    // MARK: - Dragged down or up to close

    @objc private func dragged(_ pan: UIPanGestureRecognizer) {
        guard let page = current?.view else { return }
        let offset = pan.translation(in: view).y
        switch pan.state {
        case .changed:
            page.transform = CGAffineTransform(translationX: 0, y: offset)
            view.backgroundColor = .black.withAlphaComponent(1 - min(1, abs(offset) / 80))
            setChromeAlpha(controlsHidden ? 0 : 1 - min(1, abs(offset) / 50))

        case .ended, .cancelled:
            let velocity = pan.velocity(in: view).y
            if pan.state == .ended, abs(offset) > view.bounds.height / 4 || abs(velocity) > 1000 {
                isClosing = true
                let away = (velocity == 0 ? offset : velocity) < 0 ? -view.bounds.height : view.bounds.height
                UIView.animate(withDuration: SharedStyle.Motion.standard, delay: 0, options: .curveLinear) {
                    page.transform = CGAffineTransform(translationX: 0, y: away)
                    self.view.backgroundColor = .clear
                } completion: { _ in
                    self.finish()
                }
            } else {
                UIView.animate(withDuration: SharedStyle.Motion.slow, delay: 0, usingSpringWithDamping: 0.9, initialSpringVelocity: 0) {
                    page.transform = .identity
                    self.view.backgroundColor = .black
                    self.setChromeAlpha(self.controlsHidden ? 0 : 1)
                }
            }

        default:
            break
        }
    }

    // MARK: - Over and under the picture

    private func setChromeAlpha(_ alpha: CGFloat) {
        for chrome in [closeButton, titleBar.view, footer.view] {
            chrome?.alpha = alpha
        }
    }

    private func updateChrome() {
        let item = current?.item ?? source.items.first
        titleBar.rootView = PhotoViewerTitle(item: item)
        footer.rootView = PhotoViewerFooter(
            caption: item?.caption,
            notice: notice,
            canAct: current?.fileURL != nil,
            canShowInChat: showInChat != nil,
            onShare: { [weak self] in self?.share() },
            onSave: { [weak self] in self?.save() },
            onShowInChat: { [weak self] in self?.goToMessage() }
        )
    }

    private func share() {
        guard let fileURL = current?.fileURL else { return }
        let sheet = UIActivityViewController(activityItems: [fileURL], applicationActivities: nil)
        sheet.popoverPresentationController?.sourceView = footer.view
        sheet.popoverPresentationController?.sourceRect = CGRect(x: 0, y: 0, width: 88, height: footer.view.bounds.height / 2)
        present(sheet, animated: true)
    }

    private func save() {
        guard let fileURL = current?.fileURL, let attachment = current?.item.attachment else { return }
        Task {
            do {
                // Photos on the phone, a folder on the mac (`AttachmentSaver`)
                guard let saved = try await AttachmentSaver.save(fileURL, name: attachment.name, isVideo: attachment.isVideo, from: self) else { return }
                show(notice: saved)
            } catch {
                show(notice: XMPPError.from(error).message)
            }
        }
    }

    private func show(notice: String) {
        self.notice = notice
        updateChrome()
        Task {
            try? await Task.sleep(for: .seconds(2))
            guard self.notice == notice else { return }
            self.notice = nil
            updateChrome()
        }
    }

    private func goToMessage() {
        guard let timestamp = current?.item.message.timestamp, let showInChat else { return }
        afterClose = { showInChat(timestamp) }
        close()
    }
}

extension PhotoViewerController: UIGestureRecognizerDelegate {
    /// only a vertical drag of a picture that is not zoomed
    func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
        guard let pan = recognizer as? UIPanGestureRecognizer, let current, !current.isZoomed, !isClosing else { return false }
        let velocity = pan.velocity(in: view)
        return abs(velocity.y) > abs(velocity.x)
    }
}

extension PhotoViewerController: UIPageViewControllerDelegate {
    /// the bubble shows again while another picture is in front
    func pageViewController(_: UIPageViewController, didFinishAnimating _: Bool, previousViewControllers _: [UIViewController], transitionCompleted _: Bool) {
        origin?.setHidden(current?.item.id == openedID)
        updateChrome()
    }
}

extension PhotoViewerController: UIPageViewControllerDataSource {
    func pageViewController(_: UIPageViewController, viewControllerBefore viewController: UIViewController) -> UIViewController? {
        guard let shown = viewController as? PhotoViewerPage, let index = source.index(of: shown.item.id) else { return nil }
        if index < 3 {
            Task { await source.loadOlder() }
        }
        return index > 0 ? page(for: source.items[index - 1]) : nil
    }

    func pageViewController(_: UIPageViewController, viewControllerAfter viewController: UIViewController) -> UIViewController? {
        guard let shown = viewController as? PhotoViewerPage, let index = source.index(of: shown.item.id), index + 1 < source.items.count else {
            return nil
        }
        return page(for: source.items[index + 1])
    }
}

/// fitted and still until zoomed, up to three times the fit; a picture
/// smaller than the screen keeps its own size, a pixel for a point
@MainActor
final class PhotoViewerPage: UIViewController, UIScrollViewDelegate {
    let item: PhotoViewerItem
    var onTap: (() -> Void)?
    var onLoaded: (() -> Void)?
    private(set) var fileURL: URL?

    private let attachments: AttachmentService
    private let owner: BareJID
    private let chat: BareJID
    private let maxPixelSize: Int
    /// the reader opened this picture or tapped its Download: fetched as asked, else under the autofetch rule
    private var asked: Bool
    private let isContact: Bool
    private let scrollView = UIScrollView()
    private let imageView = UIImageView()
    private let spinner = UIActivityIndicatorView(style: .large)
    private let retryButton = UIButton(type: .system)
    private var loadTask: Task<Void, Never>?
    private var natural: CGSize?

    init(item: PhotoViewerItem, attachments: AttachmentService, owner: BareJID, chat: BareJID, maxPixelSize: Int, asked: Bool, isContact: Bool) {
        self.item = item
        self.attachments = attachments
        self.owner = owner
        self.chat = chat
        self.maxPixelSize = maxPixelSize
        self.asked = asked
        self.isContact = isContact
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        loadTask?.cancel()
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        scrollView.frame = view.bounds
        scrollView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        scrollView.delegate = self
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.showsVerticalScrollIndicator = false
        scrollView.contentInsetAdjustmentBehavior = .never
        scrollView.decelerationRate = .fast
        view.addSubview(scrollView)
        scrollView.addSubview(imageView)

        spinner.color = .white
        spinner.center = CGPoint(x: view.bounds.midX, y: view.bounds.midY)
        spinner.autoresizingMask = [.flexibleLeftMargin, .flexibleRightMargin, .flexibleTopMargin, .flexibleBottomMargin]
        view.addSubview(spinner)

        var configuration = UIButton.Configuration.gray()
        configuration.cornerStyle = .capsule
        configuration.baseForegroundColor = .white
        retryButton.configuration = configuration
        retryButton.addTarget(self, action: #selector(retry), for: .primaryActionTriggered)
        retryButton.autoresizingMask = spinner.autoresizingMask
        retryButton.isHidden = true
        view.addSubview(retryButton)

        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(doubleTapped(_:)))
        doubleTap.numberOfTapsRequired = 2
        scrollView.addGestureRecognizer(doubleTap)
        let tap = UITapGestureRecognizer(target: self, action: #selector(tapped))
        tap.require(toFail: doubleTap)
        scrollView.addGestureRecognizer(tap)

        if let thumb = AttachmentThumbCache.thumb(item.attachment) {
            show(thumb)
        }
        load()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        fit()
    }

    func viewForZooming(in _: UIScrollView) -> UIView? {
        imageView
    }

    func scrollViewDidZoom(_: UIScrollView) {
        center()
        scrollView.isScrollEnabled = isZoomed
    }

    var isZoomed: Bool {
        scrollView.zoomScale > scrollView.minimumZoomScale + 0.001
    }

    var picture: UIImage? {
        imageView.image
    }

    /// where the picture lies when not zoomed, in `target`'s space
    func restingFrame(in target: UIView) -> CGRect? {
        imageView.frame.isEmpty || isZoomed ? nil : imageView.convert(imageView.bounds, to: target)
    }

    /// the file's own size, read from its header when it is on disk
    func measure() async {
        guard natural == nil,
              case .loaded(let fileURL, _) = await attachments.state(of: item.attachment, account: owner)
        else { return }
        measure(fileURL)
    }

    private func measure(_ fileURL: URL) {
        guard natural == nil,
              let size = AttachmentMediaInspector.imageDimensions(forFileAt: fileURL)
        else { return }
        natural = CGSize(width: size.width, height: size.height)
        place()
    }

    /// the picture as drawn, in `target`'s space
    func shownPicture(in target: UIView) -> (image: UIImage, frame: CGRect)? {
        guard let image = imageView.image else { return nil }
        return (image, imageView.convert(imageView.bounds, to: target))
    }

    @objc private func tapped() {
        onTap?()
    }

    @objc private func doubleTapped(_ recognizer: UITapGestureRecognizer) {
        if isZoomed {
            scrollView.setZoomScale(scrollView.minimumZoomScale, animated: true)
            return
        }
        let scale = scrollView.maximumZoomScale
        let point = recognizer.location(in: imageView)
        let size = CGSize(width: scrollView.bounds.width / scale, height: scrollView.bounds.height / scale)
        scrollView.zoom(to: CGRect(x: point.x - size.width / 2, y: point.y - size.height / 2, width: size.width, height: size.height), animated: true)
    }

    @objc private func retry() {
        asked = true
        load()
    }

    /// Download for a picture the autofetch rule left, Try again after the reader's own try
    private func offerRetry() {
        retryButton.configuration?.title = asked
            ? String(localized: "Gallery.retry", defaultValue: "Try again")
            : String(localized: "Chat.Attachments.download", defaultValue: "Download")
        retryButton.sizeToFit()
        retryButton.center = CGPoint(x: view.bounds.midX, y: view.bounds.midY)
        retryButton.isHidden = false
    }

    private func load() {
        loadTask?.cancel()
        retryButton.isHidden = true
        let attachment = item.attachment
        let owner = owner
        let chat = chat
        let attachments = attachments
        let maxPixelSize = maxPixelSize
        let asked = asked
        let isContact = isContact
        let message = item.message
        loadTask = Task { [weak self] in
            var state = await attachments.state(of: attachment, account: owner)
            if !state.isLoaded {
                self?.spinner.startAnimating()
                if asked {
                    await attachments.fetch(attachment, account: owner, chat: chat, automatic: false)
                } else {
                    await attachments.fetchNeighbour(attachment, of: message, account: owner, chat: chat, isContact: isContact)
                }
                state = await attachments.state(of: attachment, account: owner)
            }
            guard !Task.isCancelled, let self else { return }
            if case .loaded(let fileURL, _) = state {
                measure(fileURL)
            }
            spinner.stopAnimating()
            guard case .loaded(let fileURL, _) = state,
                  let image = await PeerImageDecoder.image(at: fileURL, maxPixelSize: maxPixelSize, limit: .picture)
            else {
                offerRetry()
                return
            }
            guard !Task.isCancelled else { return }
            self.fileURL = fileURL
            show(image)
            onLoaded?()
        }
    }

    private func show(_ image: UIImage) {
        imageView.image = image
        place()
    }

    private func place() {
        let size = natural ?? imageView.image?.size ?? .zero
        guard size.width > 0, size.height > 0 else { return }
        // the thumbnail's zoom is undone first, or the frame is set under its scale
        scrollView.minimumZoomScale = 1
        scrollView.maximumZoomScale = 1
        scrollView.zoomScale = 1
        imageView.frame = CGRect(origin: .zero, size: size)
        scrollView.contentSize = size
        fit(reset: true)
    }

    /// a picture not zoomed stays fitted when the window changes
    private func fit(reset: Bool = false) {
        let size = imageView.bounds.size
        guard size.width > 0, size.height > 0, scrollView.bounds.width > 0 else { return }
        let wasFitted = reset || !isZoomed
        let bounds = scrollView.bounds.size
        let widthScale = bounds.width / size.width
        let heightScale = bounds.height / size.height
        let fitScale = min(widthScale, heightScale)
        let minimum = natural == nil ? fitScale : min(fitScale, 1)
        var maximum = max(max(widthScale, heightScale), minimum * 3)
        if abs(maximum - minimum) < 0.01 {
            maximum = minimum
        }
        scrollView.minimumZoomScale = minimum
        scrollView.maximumZoomScale = maximum
        if wasFitted {
            scrollView.zoomScale = minimum
        } else {
            scrollView.zoomScale = min(max(scrollView.zoomScale, minimum), maximum)
        }
        scrollView.isScrollEnabled = isZoomed
        center()
    }

    private func center() {
        let bounds = scrollView.bounds.size
        var frame = imageView.frame
        frame.origin.x = frame.width < bounds.width ? (bounds.width - frame.width) / 2 : 0
        frame.origin.y = frame.height < bounds.height ? (bounds.height - frame.height) / 2 : 0
        imageView.frame = frame
    }
}
