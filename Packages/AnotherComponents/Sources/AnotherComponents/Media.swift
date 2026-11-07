import AnotherDesign
import AnotherFormat
import SwiftUI

/// Upload or download progress; spins while the size is not known.
public struct ProgressRing: View {
    let progress: Double?
    let size: CGFloat

    public init(_ progress: Double?, size: CGFloat = 36) {
        (self.progress, self.size) = (progress, size)
    }

    public var body: some View {
        ZStack {
            Circle().stroke(.quaternary, lineWidth: 3)
            if let progress {
                Circle().trim(from: 0, to: max(0.02, min(progress, 1)))
                    .stroke(.accent, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.default, value: progress)
            } else {
                ProgressView().controlSize(.small)
            }
        }
        .frame(width: size, height: size)
        .accessibilityElement()
        .accessibilityValue(progress.map { Text($0, format: .percent.precision(.fractionLength(0))) } ?? Text("Loading", bundle: .module))
    }
}

/// A picture or video in a bubble, an album, a gallery, a quote, the
/// attachments before sending. The caller gives the frame.
public struct MediaThumbnail: View {
    public enum State: Sendable, Equatable {
        case ready
        /// A video or a GIF: a play button, and its length if known.
        case playable(duration: Double?)
        case loading(Double?)
        /// Not downloaded yet: tap to fetch.
        case remote
        case failed
    }

    let image: Image?
    let placeholder: String
    let state: State

    public init(_ image: Image?, placeholder: String = "photo", state: State = .ready) {
        (self.image, self.placeholder, self.state) = (image, placeholder, state)
    }

    public var body: some View {
        Rectangle().fill(.quaternary)
            .overlay {
                if let image {
                    image.resizable().scaledToFill()
                } else if state == .ready || state == .playable(duration: nil) {
                    Image(systemName: placeholder).font(.title2).foregroundStyle(.secondary)
                }
            }
            .clipped()
            .overlay { center }
            .overlay(alignment: .bottomLeading) {
                if case .playable(let length?) = state {
                    Tag(Text(verbatim: duration(length)), style: .onMedia).padding(Space.tight)
                }
            }
    }

    @ViewBuilder private var center: some View {
        switch state {
        case .ready: EmptyView()
        case .playable: badge("play.fill")
        case .loading(let progress): ProgressRing(progress, size: 44).background(.ultraThinMaterial, in: .circle)
        case .remote: badge("arrow.down")
        case .failed: badge("exclamationmark.triangle.fill")
        }
    }

    private func badge(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .font(.title3)
            .foregroundStyle(.white)
            .frame(width: 44, height: 44)
            .background(.black.opacity(0.45), in: .circle)
    }
}

/// A file: its kind's symbol (or progress), name and size.
public struct FileTile: View {
    let name: String
    let mime: String
    let size: Int64?
    let progress: Double??

    /// `progress`: nil when done, `.some(nil)` while it starts, a fraction after.
    public init(name: String, mime: String, size: Int64? = nil, progress: Double?? = nil) {
        (self.name, self.mime, self.size, self.progress) = (name, mime, size, progress)
    }

    public var body: some View {
        HStack(spacing: Space.medium) {
            Group {
                if let progress {
                    ProgressRing(progress, size: 40)
                } else {
                    Image(systemName: fileSymbol(mime: mime))
                        .font(.title3)
                        .foregroundStyle(.accent)
                        .frame(width: 40, height: 40)
                        .background(.fill.tertiary, in: .rect(cornerRadius: 10))
                }
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: name).font(.subheadline.weight(.medium)).lineLimit(2).truncationMode(.middle)
                if let size {
                    Text(size, format: .byteCount(style: .file)).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}
