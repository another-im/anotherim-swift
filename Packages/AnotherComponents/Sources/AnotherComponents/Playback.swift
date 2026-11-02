import AnotherDesign
import AnotherFormat
import AVFoundation
import SwiftUI

/// A voice message: play and pause, how far along, the time, and the speed
/// (1×, 1.5×, 2×). It plays the file it is given; without one (not yet
/// downloaded) the button asks for it through `onLoad`.
public struct VoiceNoteView: View {
    let file: URL?
    let duration: TimeInterval?
    let tint: Color
    let onLoad: () -> Void
    @State private var player = VoicePlayer()

    public init(file: URL?, duration: TimeInterval?, tint: Color = .accent, onLoad: @escaping () -> Void = {}) {
        (self.file, self.duration, self.tint, self.onLoad) = (file, duration, tint, onLoad)
    }

    public var body: some View {
        HStack(spacing: Space.small) {
            Button {
                if let file { player.toggle(file) } else { onLoad() }
            } label: {
                Image(systemName: file == nil ? "arrow.down" : (player.isPlaying ? "pause.fill" : "play.fill"))
                    .font(.title3)
                    .frame(width: 36, height: 36)
                    .background(tint.opacity(0.18), in: .circle)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(player.isPlaying ? Text("Pause", bundle: .module) : Text("Play", bundle: .module))
            .accessibilityIdentifier("voice.play")
            VStack(alignment: .leading, spacing: 4) {
                ProgressView(value: player.progress)
                    .tint(tint)
                HStack {
                    Text(verbatim: AnotherFormat.duration(player.isPlaying || player.progress > 0 ? player.elapsed : (duration ?? 0)))
                    Spacer()
                    Button { player.nextRate() } label: {
                        Text(verbatim: player.rate == 1 ? "1×" : player.rate == 1.5 ? "1.5×" : "2×")
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text("Playback speed", bundle: .module))
                }
                .font(.messageMeta.monospacedDigit())
                .foregroundStyle(.secondary)
            }
        }
        .frame(minWidth: 180, maxWidth: 260)
        .onDisappear { player.stop() }
    }
}

/// `AVAudioPlayer` behind an observable: one note at a time.
@MainActor
@Observable
final class VoicePlayer: NSObject, AVAudioPlayerDelegate {
    private(set) var isPlaying = false
    private(set) var progress = 0.0
    private(set) var elapsed: TimeInterval = 0
    private(set) var rate: Float = 1
    @ObservationIgnored private var player: AVAudioPlayer?
    @ObservationIgnored private var ticker: Task<Void, Never>?

    func toggle(_ file: URL) {
        if isPlaying {
            player?.pause()
            isPlaying = false
            return
        }
        if player?.url != file {
            #if os(iOS)
            try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
            try? AVAudioSession.sharedInstance().setActive(true)
            #endif
            player = try? AVAudioPlayer(contentsOf: file)
            player?.enableRate = true
            player?.delegate = self
        }
        player?.rate = rate
        isPlaying = player?.play() ?? false
        ticker?.cancel()
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                self?.tick()
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
    }

    func nextRate() {
        rate = rate == 1 ? 1.5 : rate == 1.5 ? 2 : 1
        player?.rate = rate
    }

    func stop() {
        player?.stop()
        ticker?.cancel()
        isPlaying = false
    }

    private func tick() {
        guard let player else { return }
        elapsed = player.currentTime
        progress = player.duration > 0 ? player.currentTime / player.duration : 0
        if !player.isPlaying, isPlaying { isPlaying = false }
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully _: Bool) {
        Task { @MainActor in
            self.isPlaying = false
            self.progress = 0
            self.elapsed = 0
            self.ticker?.cancel()
        }
    }
}

/// A link's card under its message: the picture the sender attached, the
/// site, the title, a line of the summary.
public struct LinkPreviewCard: View {
    let url: URL
    let title: String
    let summary: String
    let site: String
    let image: Image?

    public init(url: URL, title: String, summary: String = "", site: String = "", image: Image? = nil) {
        (self.url, self.title, self.summary, self.site, self.image) = (url, title, summary, site, image)
    }

    public var body: some View {
        Link(destination: url) {
            HStack(alignment: .top, spacing: Space.small) {
                Rectangle().fill(.accent).frame(width: 3)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: site.isEmpty ? (url.host() ?? url.absoluteString) : site)
                        .font(.quoteAuthor)
                        .foregroundStyle(.accent)
                    if !title.isEmpty { Text(verbatim: title).font(.quoteText.weight(.semibold)).lineLimit(2) }
                    if !summary.isEmpty { Text(verbatim: summary).font(.quoteText).foregroundStyle(.secondary).lineLimit(3) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if let image {
                    image.resizable().scaledToFill().frame(width: 48, height: 48).clipShape(.rect(cornerRadius: 6))
                }
            }
            .padding(Space.small)
            .background(.quoteBackground, in: .rect(cornerRadius: 8))
            .foregroundStyle(.primary)
        }
        .buttonStyle(.plain)
    }
}
