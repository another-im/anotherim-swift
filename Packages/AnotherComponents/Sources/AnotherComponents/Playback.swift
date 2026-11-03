import AnotherDesign
import AnotherFormat
import AVFoundation
import SwiftUI

/// A voice message: play and pause, its loudness as bars filled as far as
/// it has played (a tap on them goes there), the time, and the speed (1×,
/// 1.5×, 2×). It plays the file it is given; without one (not yet
/// downloaded) the bars are flat and the button asks for it through `onLoad`.
public struct VoiceNoteView: View {
    let file: URL?
    let duration: TimeInterval?
    let tint: Color
    let onLoad: () -> Void
    @State private var player = VoicePlayer()
    @State private var levels: [Float] = []
    @State private var barsWidth: CGFloat = 1
    @ScaledMetric(relativeTo: .body) private var barsHeight: CGFloat = 24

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
                // A tap, not a drag: a drag in the transcript would take its scrolling.
                Waveform(levels: levels, progress: player.progress, tint: tint)
                    .frame(height: barsHeight)
                    .contentShape(.rect)
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { barsWidth = max($0, 1) }
                    .onTapGesture { location in
                        if let file { player.seek(file, to: location.x / barsWidth) }
                    }
                    .accessibilityHidden(true)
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
        .task(id: file) {
            if let file { levels = await VoiceLevels.levels(of: file, count: Waveform.bars) }
        }
    }
}

/// A voice note's loudness as bars, those already played in `tint`, the
/// rest faded; flat while the levels are not known.
struct Waveform: View {
    static let bars = 40
    let levels: [Float]
    let progress: Double
    let tint: Color

    var body: some View {
        Canvas { context, size in
            let step = size.width / CGFloat(Self.bars)
            let barWidth = max(1, step * 0.6)
            for index in 0 ..< Self.bars {
                let level = index < levels.count ? CGFloat(levels[index]) : 0
                let height = max(3, size.height * max(level, 0.12))
                let rect = CGRect(x: CGFloat(index) * step + (step - barWidth) / 2, y: (size.height - height) / 2, width: barWidth, height: height)
                let played = (Double(index) + 0.5) / Double(Self.bars) <= progress
                context.fill(Capsule().path(in: rect), with: .color(played ? tint : tint.opacity(0.35)))
            }
        }
    }
}

/// A voice note's loudness: the RMS of each of `count` equal stretches of
/// it, the loudest 1. Read off the main actor once per file; empty when
/// the file cannot be read.
@MainActor
enum VoiceLevels {
    private static var cache: [URL: [Float]] = [:]

    static func levels(of file: URL, count: Int) async -> [Float] {
        if let cached = cache[file] { return cached }
        let levels = await Task.detached(priority: .utility) { read(file, count: count) }.value
        cache[file] = levels
        return levels
    }

    /// Stretch by stretch, so a long note is never all in memory.
    nonisolated static func read(_ file: URL, count: Int) -> [Float] {
        guard let audio = try? AVAudioFile(forReading: file), audio.length > 0 else { return [] }
        let stretch = AVAudioFrameCount(max(1, audio.length / AVAudioFramePosition(count)))
        guard let buffer = AVAudioPCMBuffer(pcmFormat: audio.processingFormat, frameCapacity: stretch) else { return [] }
        var levels: [Float] = []
        while levels.count < count, (try? audio.read(into: buffer, frameCount: stretch)) != nil, buffer.frameLength > 0, let samples = buffer.floatChannelData?[0] {
            let frames = Int(buffer.frameLength)
            var sum: Float = 0
            for index in 0 ..< frames { sum += samples[index] * samples[index] }
            levels.append((sum / Float(frames)).squareRoot())
        }
        let loudest = levels.max() ?? 0
        return loudest > 0 ? levels.map { $0 / loudest } : []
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
        prepare(file)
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

    /// Go to `fraction` of the note, playing or not.
    func seek(_ file: URL, to fraction: Double) {
        prepare(file)
        guard let player else { return }
        player.currentTime = player.duration * min(max(fraction, 0), 1)
        tick()
    }

    private func prepare(_ file: URL) {
        guard player?.url != file else { return }
        #if os(iOS)
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
        try? AVAudioSession.sharedInstance().setActive(true)
        #endif
        // An Ogg Opus note (Conversations', Telegram's) is decoded first: AVAudioPlayer reads no Ogg.
        player = (try? AVAudioPlayer(contentsOf: file)) ?? (try? AVAudioPlayer(contentsOf: OpusCodec.playable(file)))
        player?.enableRate = true
        player?.delegate = self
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
