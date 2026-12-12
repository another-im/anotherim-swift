import AVFoundation
import SwiftUI

// MARK: - Voice notes and sounds

/// Play/pause, a position bar and m:ss for a voice note or any sound file
/// (anotherim-js `<aim-voice-note>`, which plays every audio attachment);
/// loads it first when the file is not here. The chat's one player plays it
/// (`ChatAudioPlayer`), so starting one stops another; outside a chat each
/// bubble has its own.
struct AttachmentVoiceNoteView: View {
    let attachment: TackyAttachment
    let state: AttachmentState
    let isOutgoing: Bool
    let onLoad: () -> Void
    let onCancel: () -> Void

    @Environment(\.chatAudio) private var chatAudio
    @StateObject private var ownAudio = ChatAudioPlayer()

    var body: some View {
        AttachmentVoiceNoteFace(
            attachment: attachment, state: state, player: chatAudio ?? ownAudio,
            onLoad: onLoad, onCancel: onCancel
        )
        .onDisappear {
            if chatAudio == nil { ownAudio.stop() }
        }
    }
}

private struct AttachmentVoiceNoteFace: View {
    let attachment: TackyAttachment
    let state: AttachmentState
    @ObservedObject var player: ChatAudioPlayer
    let onLoad: () -> Void
    let onCancel: () -> Void

    private var isCurrent: Bool { player.current == attachment.url }
    private var isPlaying: Bool { isCurrent && player.isPlaying }
    private var position: Int64 { isCurrent ? player.positionMilliseconds : 0 }

    var body: some View {
        HStack(spacing: SharedStyle.Space.x12) {
            Button(action: toggle) {
                ZStack {
                    Circle()
                        .fill(SharedStyle.Colors.Elements.active)
                        .frame(width: 40, height: 40)
                    switch state {
                    case .loading(let fraction):
                        AttachmentProgressRing(fraction: fraction, size: 26, lineWidth: 3)

                    case .failed:
                        Image(systemName: "exclamationmark")
                            .foregroundStyle(.white)

                    default:
                        Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                            .foregroundStyle(.white)
                    }
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isPlaying ? "Pause" : "Play")

            VStack(alignment: .leading, spacing: SharedStyle.Space.x4) {
                if !attachment.isVoiceNote, !attachment.name.isEmpty {
                    Text(attachment.name)
                        .font(SharedStyle.Fonts.subheadline)
                        .foregroundStyle(SharedStyle.Colors.Text.main)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                ProgressView(value: progressFraction)
                    .progressViewStyle(.linear)
                    .tint(SharedStyle.Colors.Elements.active)
                HStack {
                    Text(positionText)
                        .font(SharedStyle.Fonts.caption2)
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                        .monospacedDigit()
                    Spacer(minLength: 0)
                    if case .failed = state {
                        Text(String(localized: "Chat.Attachments.downloadFailed", defaultValue: "Download failed"))
                            .font(SharedStyle.Fonts.caption2)
                            .foregroundStyle(SharedStyle.Colors.Status.red)
                    } else if case .notLoaded = state, attachment.size > 0 {
                        Text(AttachmentFormatting.byteCount(attachment.size))
                            .font(SharedStyle.Fonts.caption2)
                            .foregroundStyle(SharedStyle.Colors.Text.sub)
                    }
                }
            }
            .frame(minWidth: 140)
        }
        .padding(.vertical, SharedStyle.Space.x4)
        .frame(maxWidth: 240)
    }

    private var totalMilliseconds: Int64 {
        if isCurrent, player.durationMilliseconds > 0 { return player.durationMilliseconds }
        return attachment.durationMilliseconds
    }

    private var progressFraction: Double {
        guard totalMilliseconds > 0 else { return 0 }
        return min(1, max(0, Double(position) / Double(totalMilliseconds)))
    }

    private var positionText: String {
        let total = AttachmentFormatting.duration(milliseconds: totalMilliseconds)
        guard isPlaying || position > 0 else { return totalMilliseconds > 0 ? total : "" }
        let at = AttachmentFormatting.duration(milliseconds: position)
        return totalMilliseconds > 0 ? "\(at) / \(total)" : at
    }

    private func toggle() {
        switch state {
        case .loaded:
            player.toggle(attachment, state: state)

        case .loading:
            player.forget(attachment.url)
            onCancel()

        case .notLoaded, .failed:
            player.toggle(attachment, state: state, load: onLoad)
        }
    }
}

/// What plays the sound: `AVAudioPlayer` in the app, a fake in the tests.
@MainActor
protocol ChatAudioEngine: AnyObject {
    /// Where the sound is, in seconds.
    var currentTime: TimeInterval { get }
    var onFinish: @MainActor () -> Void { get set }
    /// Opens the file and starts it; its length in seconds, nil when it cannot be played.
    func start(_ fileURL: URL) -> TimeInterval?
    func pause()
    func resume()
    func stop()
}

/// One chat's sounds, one at a time: starting a note stops the one that
/// plays, and a note that ends hands over to the next sound newer than it in
/// the chat (`upcoming`), loading it first when it is not here.
@MainActor
final class ChatAudioPlayer: ObservableObject {
    /// The file playing, paused or waited for; nil when none.
    @Published private(set) var current: String?
    @Published private(set) var isPlaying = false
    @Published private(set) var positionMilliseconds: Int64 = 0
    @Published private(set) var durationMilliseconds: Int64 = 0

    /// The next sound after the one at this URL, newer in the chat; nil at the end.
    var upcoming: @MainActor (String) -> TackyAttachment? = { _ in nil }
    /// A file's state now and as it changes, and its download under the autofetch rule, for a sound no bubble
    /// asked for.
    var stateOf: @MainActor (TackyAttachment) async -> AttachmentState = { _ in .notLoaded }
    var states: @MainActor (String) -> AsyncStream<AttachmentState>? = { _ in nil }
    var fetch: @MainActor (TackyAttachment) async -> Void = { _ in }

    private let engine: ChatAudioEngine
    private var ticker: Task<Void, Never>?
    private var waiting: Task<Void, Never>?

    init(engine: ChatAudioEngine? = nil) {
        self.engine = engine ?? AVChatAudioEngine()
        self.engine.onFinish = { [weak self] in self?.finished() }
    }

    /// A tap on a sound's button: pause the one playing, go on with the one
    /// paused, else start it, stopping whatever played. `load` fetches a
    /// file not here, which plays once it lands.
    func toggle(_ attachment: TackyAttachment, state: AttachmentState, load: (() -> Void)? = nil) {
        if current == attachment.url {
            if isPlaying {
                engine.pause()
                isPlaying = false
                ticker?.cancel()
                return
            }
            if waiting == nil, case .loaded = state, durationMilliseconds > 0 {
                engine.resume()
                playing()
                return
            }
        }
        begin(attachment, state: state, load: load)
    }

    /// The file's download was called off: it is not waited for any more.
    func forget(_ url: String) {
        guard current == url, waiting != nil else { return }
        reset()
    }

    func stop() {
        engine.stop()
        reset()
    }

    private func begin(_ attachment: TackyAttachment, state: AttachmentState, load: (() -> Void)?) {
        engine.stop()
        reset()
        current = attachment.url
        if case .loaded(let fileURL, _) = state {
            play(fileURL)
            return
        }
        wait(for: attachment, load: load)
    }

    private func wait(for attachment: TackyAttachment, load: (() -> Void)?) {
        let url = attachment.url
        let states = states(url)
        waiting = Task { [weak self] in
            guard let self else { return }
            if let load {
                load()
            } else {
                // a sound no bubble asked for comes only under the autofetch rule: refused, it is not waited for
                await fetch(attachment)
                let state = await stateOf(attachment)
                guard !Task.isCancelled, current == url else { return }
                switch state {
                case .loaded(let fileURL, _):
                    waiting = nil
                    play(fileURL)
                    return

                case .notLoaded, .failed:
                    reset()
                    return

                case .loading:
                    break
                }
            }
            guard let states else { return }
            for await state in states {
                guard !Task.isCancelled, current == url else { return }
                switch state {
                case .loaded(let fileURL, _):
                    waiting = nil
                    play(fileURL)
                    return

                case .failed:
                    reset()
                    return

                case .notLoaded, .loading:
                    continue
                }
            }
        }
    }

    private func play(_ fileURL: URL) {
        // A note being recorded: the playback category would stop its recorder.
        guard !AVAudioRecorderCapture.isRecording, let length = engine.start(fileURL) else {
            reset()
            return
        }
        durationMilliseconds = Int64(length * 1000)
        positionMilliseconds = 0
        playing()
    }

    private func playing() {
        isPlaying = true
        ticker?.cancel()
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(250))
                guard let self, !Task.isCancelled else { return }
                positionMilliseconds = Int64(engine.currentTime * 1000)
            }
        }
    }

    private func finished() {
        guard let url = current else { return }
        let next = upcoming(url)
        engine.stop()
        reset()
        guard let next else { return }
        current = next.url
        waiting = Task { [weak self] in
            guard let self else { return }
            let state = await stateOf(next)
            guard current == next.url else { return }
            waiting = nil
            begin(next, state: state, load: nil)
        }
    }

    private func reset() {
        waiting?.cancel()
        waiting = nil
        ticker?.cancel()
        ticker = nil
        current = nil
        isPlaying = false
        positionMilliseconds = 0
        durationMilliseconds = 0
    }

    /// The sound after `url` in a chat's window, oldest first: the next audio
    /// file of the same message, else the first of a newer one.
    static func next(after url: String, in messages: [TackyMessage]) -> TackyAttachment? {
        var passed = false
        for message in messages {
            for attachment in message.attachments where attachment.isAudio && !attachment.isSticker {
                if passed { return attachment }
                if attachment.url == url { passed = true }
            }
        }
        return nil
    }
}

/// `AVAudioPlayer` behind `ChatAudioEngine`.
@MainActor
final class AVChatAudioEngine: NSObject, ChatAudioEngine, AVAudioPlayerDelegate {
    var onFinish: @MainActor () -> Void = {}
    private var player: AVAudioPlayer?

    var currentTime: TimeInterval { player?.currentTime ?? 0 }

    func start(_ fileURL: URL) -> TimeInterval? {
        stop()
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
            try AVAudioSession.sharedInstance().setActive(true)
            let player = try Self.player(fileURL)
            player.delegate = self
            player.prepareToPlay()
            guard player.play() else { return nil }
            self.player = player
            return player.duration
        } catch {
            return nil
        }
    }

    /// a sound of a voice note's size is read whole: the cache closes when the phone locks, and it plays on
    private static func player(_ fileURL: URL) throws -> AVAudioPlayer {
        let size = (try? fileURL.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? .max
        if size <= 16 * 1024 * 1024, let data = try? Data(contentsOf: fileURL), let player = try? AVAudioPlayer(data: data) {
            return player
        }
        return try AVAudioPlayer(contentsOf: fileURL)
    }

    func pause() {
        player?.pause()
    }

    func resume() {
        player?.play()
    }

    func stop() {
        guard let player else { return }
        player.stop()
        self.player = nil
        // The session is the recorder's now if a note records.
        guard !AVAudioRecorderCapture.isRecording else { return }
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    nonisolated func audioPlayerDidFinishPlaying(_: AVAudioPlayer, successfully _: Bool) {
        Task { @MainActor [weak self] in self?.onFinish() }
    }
}

extension EnvironmentValues {
    /// The chat screen's player; outside a chat screen each bubble plays its own.
    @Entry var chatAudio: ChatAudioPlayer?
}
