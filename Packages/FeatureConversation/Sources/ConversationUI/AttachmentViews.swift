import AnotherComponents
import AnotherDesign
import AnotherModels
import ConversationCore
import QuickLook
import SwiftUI

/// A message's files: pictures and videos as an album (two columns, a
/// third alone across the top), each file a tile, voice notes a player.
/// Each one's box keeps its size from the metadata before its bytes come.
/// `flush`: edge to edge in the bubble, which rounds them.
struct AttachmentsView: View {
    let message: MessageItem
    let ink: Color
    var flush = false
    @Environment(\.bubbleWidth) private var width

    static let visualKinds: Set<Attachment.Kind> = [.image, .video, .gif, .sticker, .videoNote]
    /// A round video message's side.
    static let noteSide: CGFloat = 220

    /// How wide the pictures are in a bubble at most `width` wide.
    static func mediaWidth(_ width: CGFloat, flush: Bool) -> CGFloat {
        min(width - (flush ? 0 : 8), 300)
    }

    private var visual: [(Int, Attachment)] {
        message.attachments.enumerated().filter { Self.visualKinds.contains($0.element.kind) }.map { ($0.offset, $0.element) }
    }

    private var others: [(Int, Attachment)] {
        message.attachments.enumerated().filter { !Self.visualKinds.contains($0.element.kind) }.map { ($0.offset, $0.element) }
    }

    private var corner: CGFloat { flush ? 0 : Bubble.radius - 6 }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.tight) {
            if visual.count == 1, let (index, attachment) = visual.first, attachment.kind == .videoNote {
                // A round video message, as Telegram draws one.
                MediaTile(message: message, index: index, attachment: attachment)
                    .frame(width: Self.noteSide, height: Self.noteSide)
                    .clipShape(.circle)
            } else if visual.count == 1, let (index, attachment) = visual.first {
                MediaTile(message: message, index: index, attachment: attachment)
                    .frame(width: single(attachment).width, height: single(attachment).height)
                    .clipShape(.rect(cornerRadius: corner))
            } else if !visual.isEmpty {
                album
            }
            ForEach(others, id: \.0) { index, attachment in
                if attachment.kind == .voice || attachment.kind == .audio {
                    VoiceTile(message: message, index: index, attachment: attachment, ink: ink)
                } else {
                    FileRow(message: message, index: index, attachment: attachment)
                }
            }
        }
    }

    /// One picture: as wide as the bubble may be, as tall as its sides say, within reason.
    private func single(_ attachment: Attachment) -> CGSize {
        let side = Self.mediaWidth(width, flush: flush)
        let aspect = min(max(attachment.aspect ?? 4.0 / 3, 0.5), 2.5)
        return CGSize(width: side, height: side / aspect)
    }

    private var album: some View {
        let side = (Self.mediaWidth(width, flush: flush) - 2) / 2
        let items = visual
        let lead = items.count % 2 == 1 ? items.first : nil
        let pairs = Array(items.dropFirst(lead == nil ? 0 : 1))
        return VStack(spacing: 2) {
            if let (index, attachment) = lead {
                MediaTile(message: message, index: index, attachment: attachment)
                    .frame(width: side * 2 + 2, height: side * 1.2)
                    .clipped()
            }
            LazyVGrid(columns: [GridItem(.fixed(side), spacing: 2), GridItem(.fixed(side), spacing: 2)], spacing: 2) {
                ForEach(pairs, id: \.0) { index, attachment in
                    MediaTile(message: message, index: index, attachment: attachment)
                        .frame(width: side, height: side)
                        .clipped()
                }
            }
        }
        .clipShape(.rect(cornerRadius: corner))
    }
}

/// Follows one attachment's bytes on this device: what the client says
/// now, then each change (progress, the file).
struct MediaFollower<Content: View>: View {
    let message: MessageItem
    let index: Int
    @ViewBuilder let content: (MediaState) -> Content
    @Environment(ConversationModel.self) private var model
    @State private var state = MediaState.remote

    var body: some View {
        content(state)
            .task(id: "\(message.key) \(message.attachments[safe: index]?.url?.absoluteString ?? "")") {
                state = await model.media(message, index)
                for await next in model.mediaChanges(message, index) {
                    state = next
                }
            }
    }
}

/// A picture or a video in the bubble: the sender's tiny preview until the
/// bytes are here, then the picture; a tap fetches it, or opens it.
struct MediaTile: View {
    let message: MessageItem
    let index: Int
    let attachment: Attachment
    @Environment(ConversationModel.self) private var model
    @Environment(\.messageActions) private var actions
    @State private var image: Image?
    @State private var opened: URL?

    var body: some View {
        MediaFollower(message: message, index: index) { state in
            Button {
                if let openMedia = actions.openMedia, attachment.kind != .sticker { return openMedia(message, index) }
                switch state {
                case .loaded(let file, _): opened = file
                case .remote, .failed: Task { await model.fetchMedia(message, index) }
                case .loading: break
                }
            } label: {
                MediaThumbnail(image ?? attachment.thumbnail.flatMap(Platform.image), placeholder: attachment.kind == .video ? "video" : "photo", state: thumbnailState(state))
                    .blur(radius: image == nil && attachment.thumbnail != nil ? 8 : 0)
            }
            .buttonStyle(.plain)
            .task(id: state) { await load(state) }
        }
        .quickLookPreview($opened)
        .accessibilityLabel(attachment.kind == .video ? Text("Video", bundle: .module) : Text("Photo", bundle: .module))
        .accessibilityIdentifier("message.media")
    }

    private func thumbnailState(_ state: MediaState) -> MediaThumbnail.State {
        switch state {
        case .remote: .remote
        case .loading(let progress): .loading(progress > 0 ? progress : nil)
        case .failed: .failed
        case .loaded: attachment.kind == .video || attachment.kind == .videoNote ? .playable(duration: attachment.duration) : .ready
        }
    }

    private func load(_ state: MediaState) async {
        guard case .loaded(let file, let preview) = state else { return }
        let source = attachment.kind == .video || attachment.kind == .videoNote ? preview : (preview ?? file)
        guard let source else { return }
        let data = await Task.detached(priority: .userInitiated) { try? Data(contentsOf: source) }.value
        image = data.flatMap(Platform.image)
    }
}

/// A file: its tile, a tap fetches it or opens it in Quick Look.
struct FileRow: View {
    let message: MessageItem
    let index: Int
    let attachment: Attachment
    @Environment(ConversationModel.self) private var model
    @State private var opened: URL?

    var body: some View {
        MediaFollower(message: message, index: index) { state in
            Button {
                switch state {
                case .loaded(let file, _): opened = file
                case .remote, .failed: Task { await model.fetchMedia(message, index) }
                case .loading: break
                }
            } label: {
                FileTile(name: attachment.name.isEmpty ? String(localized: "File", bundle: .module) : attachment.name, mime: attachment.mime, size: attachment.size, progress: progress(state))
                    .frame(minWidth: 200, alignment: .leading)
            }
            .buttonStyle(.plain)
        }
        .quickLookPreview($opened)
        .accessibilityIdentifier("message.file")
    }

    private func progress(_ state: MediaState) -> Double?? {
        if case .loading(let fraction) = state { return .some(fraction > 0 ? fraction : nil) }
        return nil
    }
}

/// A voice message or a sound file, played in place.
struct VoiceTile: View {
    let message: MessageItem
    let index: Int
    let attachment: Attachment
    let ink: Color
    @Environment(ConversationModel.self) private var model

    var body: some View {
        MediaFollower(message: message, index: index) { state in
            VStack(alignment: .leading, spacing: 2) {
                if attachment.kind == .audio, !attachment.name.isEmpty {
                    Text(verbatim: attachment.name).font(.footnote.weight(.medium)).lineLimit(1)
                }
                VoiceNoteView(file: file(state), duration: attachment.duration, tint: ink) {
                    Task { await model.fetchMedia(message, index) }
                }
            }
            .foregroundStyle(ink)
        }
    }

    private func file(_ state: MediaState) -> URL? {
        if case .loaded(let file, _) = state { return file }
        return nil
    }
}

extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
