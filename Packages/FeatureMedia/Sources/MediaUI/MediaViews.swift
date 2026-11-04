import AnotherComponents
import AnotherDesign
import AnotherModels
import AnotherModelsFixtures
import MediaCore
import QuickLook
import SwiftUI

/// Follows one attachment's bytes: what the client says now, then each change.
struct MediaFollower<Content: View>: View {
    let chat: ChatID
    let client: MediaClient
    let item: MediaItem
    @ViewBuilder let content: (MediaState) -> Content
    @State private var state = MediaState.remote

    var body: some View {
        content(state)
            // The address too: the viewer swaps a chat's row for the gallery's of the same message.
            .task(id: "\(item.id) \(item.attachment?.url?.absoluteString ?? "")") {
                guard let index = item.index else { return }
                state = await client.media(chat, item.message, index)
                for await next in client.mediaChanges(chat, item.message, index) {
                    state = next
                }
            }
    }
}

/// A picture or video as a square of a grid or a strip: the sender's tiny
/// preview until the bytes are here.
struct MediaCell: View {
    let chat: ChatID
    let client: MediaClient
    let item: MediaItem
    @State private var image: Image?

    var body: some View {
        MediaFollower(chat: chat, client: client, item: item) { state in
            MediaThumbnail(image ?? item.attachment?.thumbnail.flatMap { Image(data: $0) }, placeholder: isVideo ? "video" : "photo", state: thumbnailState(state))
                .task(id: state) { image = await Self.picture(state, video: isVideo) ?? image }
        }
    }

    private var isVideo: Bool { item.attachment?.kind == .video || item.attachment?.kind == .videoNote }

    private func thumbnailState(_ state: MediaState) -> MediaThumbnail.State {
        switch state {
        case .remote: .remote
        case .loading(let progress): .loading(progress > 0 ? progress : nil)
        case .failed: .failed
        case .loaded: isVideo ? .playable(duration: item.attachment?.duration) : .ready
        }
    }

    /// The small picture when there is one, else the file itself (not a video's).
    static func picture(_ state: MediaState, video: Bool) async -> Image? {
        guard case .loaded(let file, let preview) = state, let source = video ? preview : (preview ?? file) else { return nil }
        let data = await Task.detached(priority: .userInitiated) { try? Data(contentsOf: source) }.value
        return data.flatMap { Image(data: $0) }
    }
}

// MARK: Gallery

/// A chat's media by tab and month: pictures and videos in a grid that opens
/// the viewer, files that open in Quick Look, voice notes that play, links.
public struct MediaGalleryView: View {
    @State private var model: MediaGalleryModel
    @State private var viewing: MediaViewerModel?
    @State private var opened: URL?
    @Environment(\.openURL) private var openURL

    public init(model: MediaGalleryModel) {
        _model = State(initialValue: model)
    }

    public var body: some View {
        content
            .navigationTitle(Text("Media", bundle: .module))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .modifier(TopBar {
                Picker(selection: Binding(get: { model.kind }, set: { kind in Task { await model.show(kind) } })) {
                    ForEach(MediaKind.allCases, id: \.self) { kind in title(kind).tag(kind) }
                } label: {
                    Text("Kind", bundle: .module)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .accessibilityIdentifier("media.kind")
                .padding(.horizontal, Space.medium)
                .padding(.bottom, Space.small)
            })
            .task { await model.load() }
            .mediaViewer($viewing)
            .quickLookPreview($opened)
    }

    @ViewBuilder private var content: some View {
        if model.isLoaded, model.shown.isEmpty {
            ContentUnavailableView { Label { empty } icon: { Image(systemName: symbol) } }
        } else if model.kind == .media {
            grid
        } else {
            list
        }
    }

    private var grid: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 2)], spacing: 2, pinnedViews: .sectionHeaders) {
                ForEach(model.sections) { section in
                    Section {
                        ForEach(section.items) { item in
                            Button {
                                viewing = MediaViewerModel(chat: model.chat, client: model.client, items: model.shown, selection: item.id)
                            } label: {
                                Color.clear
                                    .aspectRatio(1, contentMode: .fit)
                                    .overlay { MediaCell(chat: model.chat, client: model.client, item: item) }
                                    .clipped()
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(cellLabel(item))
                            .accessibilityIdentifier("media.cell")
                            .task { await model.loadMore(after: item) }
                        }
                    } header: {
                        month(section.month)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, Space.medium)
                            .padding(.vertical, Space.small)
                            .background(.bar)
                    }
                }
            }
        }
    }

    private var list: some View {
        List {
            ForEach(model.sections) { section in
                Section {
                    ForEach(section.items) { item in
                        row(item).task { await model.loadMore(after: item) }
                    }
                } header: {
                    month(section.month)
                }
            }
        }
    }

    @ViewBuilder private func row(_ item: MediaItem) -> some View {
        if let link = item.link {
            Button { openURL(link) } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: link.host() ?? link.absoluteString).font(.body.weight(.medium))
                    Text(verbatim: link.absoluteString).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    caption(item)
                }
            }
            .tint(.primary)
        } else if let attachment = item.attachment, let index = item.index {
            MediaFollower(chat: model.chat, client: model.client, item: item) { state in
                if model.kind == .voice {
                    VStack(alignment: .leading, spacing: Space.tight) {
                        VoiceNoteView(file: file(state), duration: attachment.duration) {
                            Task { await model.client.fetchMedia(model.chat, item.message, index) }
                        }
                        caption(item)
                    }
                } else {
                    Button {
                        if let file = file(state) {
                            opened = file
                        } else {
                            Task { await model.client.fetchMedia(model.chat, item.message, index) }
                        }
                    } label: {
                        VStack(alignment: .leading, spacing: Space.tight) {
                            FileTile(name: attachment.name.isEmpty ? String(localized: "File", bundle: .module) : attachment.name, mime: attachment.mime, size: attachment.size, progress: progress(state))
                            caption(item)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func caption(_ item: MediaItem) -> some View {
        Text(verbatim: "\(item.message.sender.name) · \(item.date.formatted(date: .abbreviated, time: .shortened))")
            .font(.caption)
            .foregroundStyle(.secondary)
    }

    /// A grid cell to VoiceOver: what it is, who sent it, when.
    private func cellLabel(_ item: MediaItem) -> Text {
        let kind = switch item.attachment?.kind {
        case .video, .videoNote: String(localized: "Video", bundle: .module)
        case .gif: String(localized: "GIF", bundle: .module)
        default: String(localized: "Photo", bundle: .module)
        }
        return Text(verbatim: [kind, item.message.sender.name, item.date.formatted(date: .abbreviated, time: .shortened)].filter { !$0.isEmpty }.joined(separator: ", "))
    }

    private func month(_ date: Date) -> some View {
        Text(verbatim: date.formatted(.dateTime.month(.wide).year())).font(.subheadline.weight(.semibold))
    }

    private func file(_ state: MediaState) -> URL? {
        if case .loaded(let file, _) = state { return file }
        return nil
    }

    private func progress(_ state: MediaState) -> Double?? {
        if case .loading(let fraction) = state { return .some(fraction > 0 ? fraction : nil) }
        return nil
    }

    private func title(_ kind: MediaKind) -> Text {
        switch kind {
        case .media: Text("Media", bundle: .module)
        case .files: Text("Files", bundle: .module)
        case .voice: Text("Voice", bundle: .module)
        case .links: Text("Links", bundle: .module)
        }
    }

    private var empty: Text {
        switch model.kind {
        case .media: Text("No photos or videos", bundle: .module)
        case .files: Text("No files", bundle: .module)
        case .voice: Text("No voice messages", bundle: .module)
        case .links: Text("No links", bundle: .module)
        }
    }

    private var symbol: String {
        switch model.kind {
        case .media: "photo.on.rectangle"
        case .files: "doc"
        case .voice: "waveform"
        case .links: "link"
        }
    }
}

/// A bar over the top edge: the system's (its scroll edge) on 26 and
/// later, an inset on the bar's material before.
private struct TopBar<Bar: View>: ViewModifier {
    @ViewBuilder let bar: () -> Bar

    func body(content: Content) -> some View {
        if #available(iOS 26, macOS 26, *) {
            content.safeAreaBar(edge: .top, content: bar)
        } else {
            content.safeAreaInset(edge: .top) { bar().background(.bar) }
        }
    }
}

// MARK: Strip

/// A chat's details' media: the newest pictures in a row that open the
/// viewer, and the whole gallery a tap away. Nothing when the chat has none.
public struct MediaStrip: View {
    @State private var model: MediaGalleryModel
    @State private var viewing: MediaViewerModel?
    @State private var showsAll = false

    public init(chat: ChatID, client: MediaClient) {
        _model = State(initialValue: MediaGalleryModel(chat: chat, client: client))
    }

    private var total: Int { model.counts.values.reduce(0, +) }

    public var body: some View {
        Section {
            // A row while loading: an empty section has no view to run the task.
            if !model.isLoaded {
                ProgressView().frame(maxWidth: .infinity)
            }
            if !model.shown.isEmpty {
                ScrollView(.horizontal) {
                    HStack(spacing: Space.tight) {
                        ForEach(model.shown.prefix(12)) { item in
                            Button {
                                viewing = MediaViewerModel(chat: model.chat, client: model.client, items: model.shown, selection: item.id)
                            } label: {
                                MediaCell(chat: model.chat, client: model.client, item: item)
                                    .frame(width: 72, height: 72)
                                    .clipShape(.rect(cornerRadius: 8))
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("media.strip.item")
                        }
                    }
                }
                .scrollIndicators(.hidden)
                .mediaViewer($viewing)
            }
            if total > 0 {
                Button { showsAll = true } label: {
                    LabeledContent {
                        Text(verbatim: "\(total)")
                    } label: {
                        Label { Text("All media", bundle: .module) } icon: { Image(systemName: "photo.on.rectangle") }
                    }
                }
                .tint(.primary)
                .accessibilityIdentifier("media.all")
                .sheet(isPresented: $showsAll) { gallery }
            }
        }
        // On the section, so on each of its rows: `load` reads once.
        .task { await model.load() }
    }

    private var gallery: some View {
        NavigationStack {
            MediaGalleryView(model: MediaGalleryModel(chat: model.chat, client: model.client))
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        CloseButton(fallback: Text("Done", bundle: .module)) { showsAll = false }
                    }
                }
        }
        #if os(macOS)
        .frame(minWidth: 560, minHeight: 600)
        #endif
    }
}

#Preview("Gallery") {
    NavigationStack {
        MediaGalleryView(model: MediaGalleryModel(chat: ChatID(account: Fixtures.account, jid: Fixtures.alice.jid), client: .fixture()))
    }
}
