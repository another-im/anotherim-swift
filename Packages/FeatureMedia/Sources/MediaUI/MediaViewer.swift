import AnotherComponents
import AnotherDesign
import AnotherModels
import AnotherModelsFixtures
import AVKit
import MediaCore
import SwiftUI

public extension View {
    /// The viewer over everything on a phone, a sheet on the Mac.
    func mediaViewer(_ model: Binding<MediaViewerModel?>) -> some View {
        #if os(iOS)
        fullScreenCover(item: model) { MediaViewer(model: $0) }
        #else
        sheet(item: model) { MediaViewer(model: $0).frame(minWidth: 720, minHeight: 540) }
        #endif
    }
}

/// A chat's pictures and videos one at a time on black: swiped through
/// (arrows and the arrow keys on the Mac), pinched or double-tapped to
/// zoom, dragged down to close (a phone); who sent it and when above, its
/// caption below, a tap hides both; Share sends the file on.
public struct MediaViewer: View {
    @State private var model: MediaViewerModel
    @Environment(\.dismiss) private var dismiss
    @State private var files: [MediaItem.ID: URL] = [:]
    @State private var chromeHidden = false
    @State private var zoomed = false
    @State private var drag: CGFloat = 0

    public init(model: MediaViewerModel) {
        _model = State(initialValue: model)
    }

    public var body: some View {
        ZStack {
            Color.black.opacity(1 - min(abs(drag) / 400, 0.6)).ignoresSafeArea()
            pager
                .offset(y: drag)
                #if os(iOS)
                .simultaneousGesture(dismissal, isEnabled: !zoomed)
                #endif
        }
        .overlay(alignment: .top) { if !chromeHidden { top } }
        .overlay(alignment: .bottom) { if !chromeHidden { bottom } }
        .animation(.easeOut(duration: 0.2), value: chromeHidden)
        .environment(\.colorScheme, .dark)
        .task { await model.locate() }
        .onChange(of: model.selection) { _, selection in
            zoomed = false
            Task { await model.loadOlder(near: selection) }
        }
        #if os(iOS)
        .statusBarHidden(chromeHidden)
        #endif
    }

    @ViewBuilder private var pager: some View {
        #if os(iOS)
        TabView(selection: $model.selection) {
            ForEach(model.items) { item in
                page(item).tag(Optional(item.id))
            }
        }
        .tabViewStyle(.page(indexDisplayMode: .never))
        .ignoresSafeArea()
        #else
        if let item = model.current {
            page(item).id(item.id)
                .focusable()
                .focusEffectDisabled()
                .onKeyPress(.leftArrow) { step(-1); return .handled }
                .onKeyPress(.rightArrow) { step(1); return .handled }
                .onKeyPress(.escape) { dismiss(); return .handled }
        }
        #endif
    }

    private func page(_ item: MediaItem) -> some View {
        MediaPage(chat: model.chat, client: model.client, item: item, zoomed: $zoomed) { file in files[item.id] = file }
            .contentShape(.rect)
            .onTapGesture { chromeHidden.toggle() }
    }

    #if os(iOS)
    private var dismissal: some Gesture {
        DragGesture(minimumDistance: 24)
            .onChanged { value in
                if abs(value.translation.height) > abs(value.translation.width) { drag = value.translation.height }
            }
            .onEnded { _ in
                if abs(drag) > 120 {
                    dismiss()
                } else {
                    withAnimation(.spring(duration: 0.25)) { drag = 0 }
                }
            }
    }
    #endif

    private func step(_ by: Int) {
        guard let place = model.items.firstIndex(where: { $0.id == model.selection }), model.items.indices.contains(place + by) else { return }
        model.selection = model.items[place + by].id
    }

    // MARK: Chrome

    private var top: some View {
        HStack {
            Button { dismiss() } label: {
                Image(systemName: "xmark").font(.body.weight(.semibold)).frame(width: 44, height: 44)
            }
            .anotherGlass(in: .circle)
            .accessibilityLabel(Text("Close", bundle: .module))
            .keyboardShortcut(.cancelAction)
            Spacer()
            if let item = model.current {
                VStack(spacing: 0) {
                    Text(verbatim: item.message.sender.name).font(.subheadline.weight(.semibold))
                    Text(verbatim: item.date.formatted(date: .abbreviated, time: .shortened)).font(.caption).foregroundStyle(.secondary)
                }
                .lineLimit(1)
            }
            Spacer()
            if let item = model.current, let file = files[item.id] {
                ShareLink(item: file) {
                    Image(systemName: "square.and.arrow.up").font(.body.weight(.semibold)).frame(width: 44, height: 44)
                }
                .anotherGlass(in: .circle)
            } else {
                Color.clear.frame(width: 44, height: 44)
            }
        }
        .buttonStyle(.plain)
        .foregroundStyle(.white)
        .padding(.horizontal, Space.medium)
    }

    @ViewBuilder private var bottom: some View {
        VStack(spacing: Space.small) {
            if let body = model.current?.message.body, !body.isEmpty {
                Text(verbatim: body)
                    .font(.body)
                    .foregroundStyle(.white)
                    .lineLimit(5)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(Space.medium)
                    .background(.black.opacity(0.5), in: .rect(cornerRadius: 12))
            }
            #if os(macOS)
            HStack {
                Button { step(-1) } label: { Image(systemName: "chevron.left").frame(width: 44, height: 44) }
                    .anotherGlass(in: .circle)
                    .disabled(model.items.first?.id == model.selection)
                Spacer()
                Button { step(1) } label: { Image(systemName: "chevron.right").frame(width: 44, height: 44) }
                    .anotherGlass(in: .circle)
                    .disabled(model.items.last?.id == model.selection)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.white)
            #endif
        }
        .padding(Space.medium)
    }
}

/// One picture or video: fetched when it comes up, then shown whole.
private struct MediaPage: View {
    let chat: ChatID
    let client: MediaClient
    let item: MediaItem
    @Binding var zoomed: Bool
    let onFile: (URL) -> Void
    @State private var image: Image?

    private var isVideo: Bool { item.attachment?.kind == .video || item.attachment?.kind == .videoNote }

    var body: some View {
        MediaFollower(chat: chat, client: client, item: item) { state in
            Group {
                switch state {
                case .loaded(let file, _) where isVideo:
                    VideoPage(file: file)
                case .loaded:
                    if let image { ZoomableImage(image: image, zoomed: $zoomed) } else { ProgressView() }
                case .loading(let progress):
                    ProgressRing(progress > 0 ? progress : nil, size: 56)
                case .remote, .failed:
                    MediaThumbnail(item.attachment?.thumbnail.flatMap { Image(data: $0) }, placeholder: isVideo ? "video" : "photo", state: state == .remote ? .remote : .failed)
                        .aspectRatio(item.attachment?.aspect ?? 4.0 / 3, contentMode: .fit)
                        .onTapGesture { fetch() }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .task(id: state) {
                if state == .remote { fetch() }
                if case .loaded(let file, _) = state {
                    onFile(file)
                    if !isVideo { image = await MediaCell.picture(.loaded(file: file, preview: nil), video: false) }
                }
            }
        }
    }

    private func fetch() {
        guard let index = item.index else { return }
        Task { await client.fetchMedia(chat, item.message, index) }
    }
}

/// A picture to pinch and drag about; a double tap zooms in or back out.
private struct ZoomableImage: View {
    let image: Image
    @Binding var zoomed: Bool
    @State private var scale: CGFloat = 1
    @State private var settled: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var moved: CGSize = .zero

    var body: some View {
        image
            .resizable()
            .scaledToFit()
            .scaleEffect(scale)
            .offset(offset)
            .gesture(
                MagnifyGesture()
                    .onChanged { scale = min(max(settled * $0.magnification, 1), 6) }
                    .onEnded { _ in settle() }
            )
            .gesture(
                DragGesture()
                    .onChanged { offset = CGSize(width: moved.width + $0.translation.width, height: moved.height + $0.translation.height) }
                    .onEnded { _ in moved = offset },
                isEnabled: zoomed
            )
            .onTapGesture(count: 2) {
                withAnimation(.spring(duration: 0.3)) { scale = scale > 1 ? 1 : 2.5 }
                settle()
            }
            .onChange(of: zoomed) { _, zoomed in
                if !zoomed, scale != 1 { withAnimation { scale = 1 }; settle() }
            }
    }

    private func settle() {
        settled = scale
        if scale == 1 {
            offset = .zero
            moved = .zero
        }
        zoomed = scale > 1
    }
}

/// A video, ready to play; it stops when its page goes.
private struct VideoPage: View {
    let file: URL
    @State private var player: AVPlayer?

    var body: some View {
        VideoPlayer(player: player)
            .onAppear { player = player ?? AVPlayer(url: file) }
            .onDisappear { player?.pause() }
    }
}

#Preview("Viewer") {
    MediaViewer(model: MediaViewerModel(
        chat: ChatID(account: Fixtures.account, jid: Fixtures.alice.jid), client: .fixture(),
        items: MediaItem.items(of: Fixtures.gallery.reversed(), kind: .media), selection: nil
    ))
}
