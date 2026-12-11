import SwiftUI

/// a picture read for the viewer, and its file when there is one to share or save
struct PhotoViewerPicture {
    let image: UIImage
    var fileURL: URL?
}

/// reads a picture for the viewer; `asked` is a reader's tap on it, else it loads under the bubbles' autofetch rule
typealias PhotoViewerLoader = @MainActor (_ item: PhotoViewerItem, _ asked: Bool) async -> PhotoViewerPicture?

/// The app's own photo viewer: a chat's pictures on black, the older to the left with a gap between them; who
/// sent the one on screen and when over it, its words and what can be done with it under it. A tap hides all
/// that, a pinch or a double tap zooms, a drag up or down closes. Always dark.
struct PhotoViewerScreen: View {
    static let gap: CGFloat = 40

    let source: PhotoViewerSource
    let openedID: String
    let load: PhotoViewerLoader
    var onShowInChat: ((Int64) -> Void)?
    var origin: PhotoViewerOrigin?
    let onClose: () -> Void

    @State private var items: [PhotoViewerItem]
    @State private var current: String?
    @State private var showsChrome = true
    @State private var files: [String: URL] = [:]
    @State private var isZoomed = false
    @State private var pull: CGFloat = 0
    @State private var notice: String?
    /// the picture between the bubble and the viewer
    @State private var flight: PhotoViewerFlight?
    /// how much of the black ground and the chrome is in: 0 while the picture grows from its bubble
    @State private var ground: Double
    @State private var showsPages: Bool
    @State private var isClosing = false
    @State private var room: CGRect = .zero
    /// the opened picture and where the viewer rests it in the window, for its way in and back into the bubble
    @State private var opened: (image: UIImage, frame: CGRect)?
    /// the picture grew before it was read: it moves on to its place once it is
    @State private var awaitsPicture = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(
        source: PhotoViewerSource,
        openedID: String,
        load: @escaping PhotoViewerLoader,
        onShowInChat: ((Int64) -> Void)? = nil,
        origin: PhotoViewerOrigin? = nil,
        onClose: @escaping () -> Void
    ) {
        self.source = source
        self.openedID = openedID
        self.load = load
        self.onShowInChat = onShowInChat
        self.origin = origin
        self.onClose = onClose
        _items = State(initialValue: source.items)
        _current = State(initialValue: openedID)
        _ground = State(initialValue: origin == nil ? 1 : 0)
        _showsPages = State(initialValue: origin == nil)
    }

    var body: some View {
        GeometryReader { geometry in
            ScrollView(.horizontal) {
                LazyHStack(spacing: Self.gap) {
                    ForEach(items, id: \.id) { item in
                        PhotoViewerPage(
                            item: item,
                            load: load,
                            isZoomed: item.id == current ? $isZoomed : .constant(false),
                            pull: item.id == current ? $pull : .constant(0),
                            onTap: tapped,
                            onLoaded: { files[item.id] = $0 },
                            onRest: { image, frame in
                                if item.id == openedID { rested(image, frame: frame) }
                            },
                            onClose: dragClose
                        )
                        .frame(width: geometry.size.width, height: geometry.size.height)
                        .id(item.id)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.viewAligned)
            .scrollPosition(id: $current)
            .scrollIndicators(.hidden)
            .scrollDisabled(isZoomed)
            .opacity(showsPages ? 1 : 0)
        }
        .ignoresSafeArea()
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { room = $0 }
        .background(Color.black.opacity((1 - min(1, abs(pull) / 80)) * ground).ignoresSafeArea())
        .overlay { flight.map(PhotoViewerFlightView.init) }
        .overlay(alignment: .top) { if showsChrome { top } }
        .overlay(alignment: .bottom) { if showsChrome { bottom } }
        .environment(\.colorScheme, .dark)
        .statusBarHidden(!showsChrome)
        .task {
            await source.loadAround()
            items = source.items
            current = openedID
        }
        .task { await grow() }
        // whatever way the viewer goes, the bubble shows again
        .onDisappear { origin?.hiding.release() }
        .onChange(of: current) { _, id in
            // the bubble shows again while another picture is in front
            if showsPages, !isClosing { origin?.hiding.hide(id == openedID) }
            isZoomed = false
            guard let id, id == items.first?.id else { return }
            Task {
                await source.loadOlder()
                items = source.items
            }
        }
    }

    private var item: PhotoViewerItem? {
        items.first { $0.id == current } ?? items.first
    }

    private var chromeOpacity: Double {
        (1 - min(1, abs(pull) / 50)) * ground
    }

    private var top: some View {
        ZStack {
            if let item {
                VStack(spacing: SharedStyle.Space.x2) {
                    Text(item.sender)
                        .font(SharedStyle.Fonts.subheadline.weight(.semibold))
                    Text(item.message.date.formatted(date: .abbreviated, time: .shortened))
                        .font(SharedStyle.Fonts.caption)
                        .opacity(0.7)
                }
                .lineLimit(1)
                .foregroundStyle(.white)
                .padding(.horizontal, SharedStyle.Space.x48 + SharedStyle.Space.x12)
                .accessibilityElement(children: .combine)
            }
            if !SharedStyle.isMac {
                KitCloseButton(tint: .white, action: close)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.leading, SharedStyle.Space.x4)
            }
        }
        .frame(maxWidth: .infinity, minHeight: SharedStyle.Size.hitTarget)
        .padding(.top, SharedStyle.Space.x8)
        .padding(.bottom, SharedStyle.Space.x24)
        .background(LinearGradient(colors: [.black.opacity(0.6), .clear], startPoint: .top, endPoint: .bottom).ignoresSafeArea())
        .opacity(chromeOpacity)
        .transition(.opacity)
    }

    private var bottom: some View {
        let fileURL = item.flatMap { files[$0.id] }
        return VStack(alignment: .leading, spacing: SharedStyle.Space.x8) {
            if let caption = item?.caption {
                Text(caption)
                    .font(SharedStyle.Fonts.messageText)
                    .lineLimit(4)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, SharedStyle.Space.x16)
            }
            ZStack {
                if let notice {
                    Text(notice)
                        .font(SharedStyle.Fonts.subheadline)
                        .transition(.opacity)
                }
                HStack {
                    share(fileURL)
                    Spacer()
                    KitMenuButton(entries: { more(fileURL) }, label: {
                        Image(systemName: "ellipsis")
                            .frame(width: SharedStyle.Size.hitTarget, height: SharedStyle.Size.hitTarget)
                            .contentShape(Rectangle())
                    })
                    .accessibilityLabel(String(localized: "ContactInfo.tile.more", defaultValue: "More"))
                }
                .font(SharedStyle.Fonts.glyph)
                .padding(.horizontal, SharedStyle.Space.x8)
            }
        }
        .foregroundStyle(.white)
        .tint(.white)
        .padding(.top, SharedStyle.Space.x24)
        .padding(.bottom, SharedStyle.Space.x4)
        .background(LinearGradient(colors: [.clear, .black.opacity(0.6)], startPoint: .top, endPoint: .bottom).ignoresSafeArea())
        .opacity(chromeOpacity)
        .transition(.opacity)
        .animation(SharedStyle.Motion.fade, value: notice)
    }

    @ViewBuilder
    private func share(_ fileURL: URL?) -> some View {
        let glyph = Image(systemName: "square.and.arrow.up")
            .frame(width: SharedStyle.Size.hitTarget, height: SharedStyle.Size.hitTarget)
            .contentShape(Rectangle())
        if let fileURL {
            ShareLink(item: fileURL) { glyph }
                .accessibilityLabel(String(localized: .chatAttachmentsShare))
        } else {
            glyph
                .opacity(SharedStyle.Dim.muted)
                .accessibilityHidden(true)
        }
    }

    private func more(_ fileURL: URL?) -> [KitMenuEntry] {
        var entries: [KitMenuEntry] = []
        if let onShowInChat, let stamp = item?.message.timestamp {
            entries.append(.item(.showInChat {
                close()
                onShowInChat(stamp)
            }))
        }
        entries.append(.item(KitMenuItem(id: "save", title: String(localized: .globalSave), systemImage: "square.and.arrow.down", isEnabled: fileURL != nil) {
            if let fileURL { save(fileURL) }
        }))
        return entries
    }

    private func save(_ fileURL: URL) {
        Task {
            do {
                try await AttachmentPhotoSaver.save(fileURL, isVideo: false)
                say(String(localized: "Chat.Attachments.savedToPhotos", defaultValue: "Saved to Photos"))
            } catch {
                say(ErrorText.message(error))
            }
        }
    }

    private func say(_ words: String) {
        notice = words
        Task {
            try? await Task.sleep(for: .seconds(2))
            if notice == words { notice = nil }
        }
    }
}

// MARK: - Coming and going

private extension PhotoViewerScreen {
    /// out of the bubble: the picture read for the viewer laid where the bubble is, in the bubble's cut, then grown
    /// in one motion to where the viewer rests it, the ground coming in under it. A picture slow to read grows from
    /// the bubble's own and moves on to its place once it is read
    func grow() async {
        guard let origin, !showsPages else { return }
        for _ in 0 ..< 10 where room.isEmpty {
            try? await Task.sleep(for: .milliseconds(10))
        }
        let start = origin.frame
        guard let image = origin.image, !reduceMotion, !start.isEmpty, !room.isEmpty else {
            withAnimation(SharedStyle.Motion.fade) { ground = 1 }
            showsPages = true
            return
        }
        guard !isClosing else { return }
        origin.hiding.hide(true)
        flight = PhotoViewerFlight(image: opened?.image ?? image, frame: start, corners: origin.corners)
        for _ in 0 ..< 25 where opened == nil {
            try? await Task.sleep(for: .milliseconds(20))
        }
        guard !isClosing else { return }
        if let opened { flight?.image = opened.image }
        let target = opened?.frame ?? PhotoViewerFlight.fitted(image, in: room)
        withAnimation(PhotoViewerFlight.motion) {
            flight?.frame = target
            flight?.corners = .none
            ground = 1
        } completion: {
            if opened != nil { land() } else { awaitsPicture = true }
        }
    }

    func rested(_ image: UIImage, frame: CGRect) {
        opened = (image, frame)
        guard awaitsPicture, !isClosing else { return }
        awaitsPicture = false
        flight?.image = image
        withAnimation(PhotoViewerFlight.motion) {
            flight?.frame = frame
        } completion: { land() }
    }

    func land() {
        guard !isClosing else { return }
        showsPages = true
        flight = nil
    }

    /// on the mac a click on the picture closes the viewer, which has no cross there
    func tapped() {
        if SharedStyle.isMac {
            close()
        } else {
            withAnimation(SharedStyle.Motion.fade) { showsChrome.toggle() }
        }
    }

    /// into the bubble when the picture on screen is the one it came out of, else faded out
    func close() {
        guard !isClosing else { return }
        guard let origin else { return onClose() }
        isClosing = true
        let end = origin.frame
        guard current == openedID, !isZoomed, !reduceMotion, !end.isEmpty, let opened else {
            withAnimation(SharedStyle.Motion.fade) {
                ground = 0
                showsPages = false
                flight = nil
            } completion: { finish() }
            return
        }
        flight = PhotoViewerFlight(image: opened.image, frame: opened.frame.offsetBy(dx: 0, dy: pull), corners: .none)
        showsPages = false
        withAnimation(PhotoViewerFlight.motion) {
            flight?.frame = end
            flight?.corners = origin.corners
            ground = 0
        } completion: { finish() }
    }

    /// dragged far or fast enough: the picture goes on its way off the screen
    func dragClose() {
        guard origin != nil, !isClosing else { return close() }
        isClosing = true
        withAnimation(.linear(duration: 0.2)) {
            pull = pull < 0 ? -room.height : room.height
            ground = 0
        } completion: { finish() }
    }

    func finish() {
        origin?.hiding.release()
        onClose()
    }
}

extension PhotoViewerScreen {
    /// the chat's own pictures: the file from the attachment store, fetched when the reader asks for it or by itself
    /// under the bubbles' autofetch rule, a contact's chat (`isContact`) only
    static func loader(attachments: AttachmentService, owner: BareJID, chat: BareJID, isContact: Bool) -> PhotoViewerLoader {
        { item, asked in
            var state = await attachments.state(of: item.attachment, account: owner)
            if !state.isLoaded {
                if asked {
                    await attachments.fetch(item.attachment, account: owner, chat: chat, automatic: false)
                } else {
                    await attachments.fetchNeighbour(item.attachment, of: item.message, account: owner, chat: chat, isContact: isContact)
                }
                state = await attachments.state(of: item.attachment, account: owner)
            }
            guard case .loaded(let fileURL, _) = state else { return nil }
            let screen = UIScreen.main.nativeBounds.size
            let side = Int(max(screen.width, screen.height)) * 3
            guard let image = await PeerImageDecoder.image(at: fileURL, maxPixelSize: side, limit: .picture) else { return nil }
            return PhotoViewerPicture(image: image, fileURL: fileURL)
        }
    }
}

/// One picture of the viewer. Unzoomed it stands still: fitted when larger than the screen, in its own size
/// when smaller. A pinch or a double tap at a point zooms, to the larger of filling the screen and three times
/// the fitted size; zoomed it is dragged about, unzoomed a drag up or down closes the viewer.
struct PhotoViewerPage: View {
    let item: PhotoViewerItem
    let load: PhotoViewerLoader
    @Binding var isZoomed: Bool
    @Binding var pull: CGFloat
    let onTap: () -> Void
    let onLoaded: (URL) -> Void
    /// the picture and where it rests in the window, once read: the flight lands on the very frame the page draws
    var onRest: (UIImage, CGRect) -> Void = { _, _ in }
    let onClose: () -> Void

    @State private var image: UIImage?
    @State private var didFail = false
    @State private var asked = false
    @State private var scale: CGFloat = 1
    @State private var steadyScale: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var steadyOffset: CGSize = .zero

    var body: some View {
        GeometryReader { geometry in
            let room = geometry.size
            ZStack {
                if let image {
                    let shown = Self.restingSize(of: image, in: room)
                    Image(uiImage: image)
                        .resizable()
                        .frame(width: shown.width, height: shown.height)
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { onRest(image, $0) }
                        .scaleEffect(scale)
                        .offset(x: offset.width, y: offset.height + pull)
                        .accessibilityLabel(item.attachment.name)
                        .gesture(zoom(shown: shown, room: room))
                        .gesture(drag(shown: shown, room: room))
                } else if didFail {
                    Button(asked ? String(localized: "Gallery.retry", defaultValue: "Try again") : String(localized: "Chat.Attachments.download", defaultValue: "Download")) {
                        asked = true
                        Task { await read() }
                    }
                    .buttonStyle(.kitSecondary)
                    .fixedSize()
                } else {
                    ProgressView()
                        .tint(.white)
                }
            }
            .frame(width: room.width, height: room.height)
            .contentShape(Rectangle())
            .gesture(
                SpatialTapGesture(count: 2)
                    .onEnded { tap in toggleZoom(at: tap.location, room: room) }
                    .exclusively(before: TapGesture().onEnded(onTap))
            )
        }
        .task(id: item.id) { await read() }
        .onChange(of: isZoomed) { _, zoomed in
            if !zoomed, scale != 1 { rest() }
        }
    }

    static func restingSize(of image: UIImage, in room: CGSize) -> CGSize {
        let natural = CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale)
        guard natural.width > 0, natural.height > 0 else { return .zero }
        let fit = min(1, room.width / natural.width, room.height / natural.height)
        return CGSize(width: natural.width * fit, height: natural.height * fit)
    }

    /// how far the resting picture may grow: to fill the screen, or three times the fitted size
    static func maximumScale(shown: CGSize, room: CGSize) -> CGFloat {
        guard shown.width > 0, shown.height > 0 else { return 1 }
        let fit = min(room.width / shown.width, room.height / shown.height)
        let fill = max(room.width / shown.width, room.height / shown.height)
        return max(1, fill, fit * 3)
    }

    private func read() async {
        didFail = false
        guard let picture = await load(item, asked) else {
            didFail = true
            return
        }
        image = picture.image
        if let fileURL = picture.fileURL { onLoaded(fileURL) }
    }

    private func zoom(shown: CGSize, room: CGSize) -> some Gesture {
        MagnifyGesture()
            .onChanged { value in
                scale = min(Self.maximumScale(shown: shown, room: room), max(1, steadyScale * value.magnification))
                offset = clamped(steadyOffset, shown: shown, room: room)
            }
            .onEnded { _ in settle(shown: shown, room: room) }
    }

    /// a drag of the picture: zoomed it moves it about, unzoomed only an upward or downward one is taken, so a
    /// sideways one is the pager's
    private func drag(shown: CGSize, room: CGSize) -> PhotoViewerPan {
        PhotoViewerPan(isZoomed: scale > 1, onChanged: { translation in
            if scale > 1 {
                let moved = CGSize(width: steadyOffset.width + translation.width, height: steadyOffset.height + translation.height)
                offset = clamped(moved, shown: shown, room: room)
            } else {
                pull = translation.height
            }
        }, onEnded: { speed in
            if scale > 1 {
                steadyOffset = offset
            } else if pull != 0 {
                if abs(pull) > room.height / 4 || abs(speed) > 1000 {
                    onClose()
                } else {
                    withAnimation(SharedStyle.Motion.fade) { pull = 0 }
                }
            }
        })
    }

    private func toggleZoom(at point: CGPoint, room: CGSize) {
        guard let image else { return }
        let shown = Self.restingSize(of: image, in: room)
        withAnimation(SharedStyle.Motion.fade) {
            if scale > 1 {
                rest()
            } else {
                scale = Self.maximumScale(shown: shown, room: room)
                let away = CGSize(width: (room.width / 2 - point.x) * (scale - 1), height: (room.height / 2 - point.y) * (scale - 1))
                offset = clamped(away, shown: shown, room: room)
                steadyScale = scale
                steadyOffset = offset
                isZoomed = scale > 1
            }
        }
    }

    private func settle(shown: CGSize, room: CGSize) {
        steadyScale = scale
        offset = clamped(offset, shown: shown, room: room)
        steadyOffset = offset
        isZoomed = scale > 1
    }

    private func rest() {
        scale = 1
        steadyScale = 1
        offset = .zero
        steadyOffset = .zero
        isZoomed = false
    }

    /// the zoomed picture never shows the ground beyond its own edge
    private func clamped(_ wanted: CGSize, shown: CGSize, room: CGSize) -> CGSize {
        let reachX = max(0, (shown.width * scale - room.width) / 2)
        let reachY = max(0, (shown.height * scale - room.height) / 2)
        return CGSize(width: min(reachX, max(-reachX, wanted.width)), height: min(reachY, max(-reachY, wanted.height)))
    }
}

extension KitMenuItem {
    /// a picture's, a file's or a link's way back to its message
    static func showInChat(_ action: @escaping () -> Void) -> KitMenuItem {
        KitMenuItem(id: "show", title: String(localized: "Gallery.showInChat", defaultValue: "Show in Chat"), systemImage: "bubble.left", action: action)
    }
}

/// The picture's pan: any way while zoomed, else only clearly upward or downward, so the pager's scroll keeps the
/// sideways swipe to the next picture.
struct PhotoViewerPan: UIGestureRecognizerRepresentable {
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var isZoomed = false

        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let pan = recognizer as? UIPanGestureRecognizer else { return false }
            if isZoomed { return true }
            let velocity = pan.velocity(in: pan.view)
            return abs(velocity.y) > abs(velocity.x)
        }

        func gestureRecognizer(_: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            other is UIPinchGestureRecognizer
        }
    }

    let isZoomed: Bool
    let onChanged: (CGSize) -> Void
    /// the vertical speed at the end
    let onEnded: (CGFloat) -> Void

    func makeCoordinator(converter _: CoordinateSpaceConverter) -> Coordinator {
        Coordinator()
    }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let recognizer = UIPanGestureRecognizer()
        recognizer.maximumNumberOfTouches = 1
        recognizer.delegate = context.coordinator
        return recognizer
    }

    func updateUIGestureRecognizer(_: UIPanGestureRecognizer, context: Context) {
        context.coordinator.isZoomed = isZoomed
    }

    func handleUIGestureRecognizerAction(_ recognizer: UIPanGestureRecognizer, context: Context) {
        let translation = context.converter.localTranslation ?? .zero
        switch recognizer.state {
        case .began, .changed:
            onChanged(CGSize(width: translation.x, height: translation.y))

        case .ended, .cancelled, .failed:
            onEnded(recognizer.state == .ended ? context.converter.localVelocity?.y ?? 0 : 0)

        default:
            break
        }
    }
}
