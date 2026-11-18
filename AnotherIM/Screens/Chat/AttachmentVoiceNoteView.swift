import AVFoundation
import SwiftUI

// MARK: - Voice notes

/// Play/pause, a position bar and m:ss for a voice note; loads it first when
/// the file is not here.
struct AttachmentVoiceNoteView: View {
    let attachment: TackyAttachment
    let state: AttachmentState
    let isOutgoing: Bool
    let onLoad: () -> Void
    let onCancel: () -> Void

    @StateObject private var player = AttachmentVoicePlayer()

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
                        Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                            .foregroundStyle(.white)
                    }
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(player.isPlaying ? "Pause" : "Play")

            VStack(alignment: .leading, spacing: SharedStyle.Space.x4) {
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
        .onChange(of: state) { _, newState in
            if case .loaded(let fileURL, _) = newState, player.pendingPlay {
                player.play(fileURL)
            }
        }
        .onDisappear {
            player.stop()
        }
    }

    private var totalMilliseconds: Int64 {
        if player.durationMilliseconds > 0 { return player.durationMilliseconds }
        return attachment.durationMilliseconds
    }

    private var progressFraction: Double {
        guard totalMilliseconds > 0 else { return 0 }
        return min(1, max(0, Double(player.positionMilliseconds) / Double(totalMilliseconds)))
    }

    private var positionText: String {
        let position = AttachmentFormatting.duration(milliseconds: player.positionMilliseconds)
        let total = AttachmentFormatting.duration(milliseconds: totalMilliseconds)
        return player.isPlaying || player.positionMilliseconds > 0 ? "\(position) / \(total)" : total
    }

    private func toggle() {
        switch state {
        case .loaded(let fileURL, _):
            if player.isPlaying {
                player.pause()
            } else {
                player.play(fileURL)
            }

        case .loading:
            player.pendingPlay = false
            onCancel()

        case .notLoaded, .failed:
            player.pendingPlay = true
            onLoad()
        }
    }
}

/// `AVAudioPlayer` behind an observable, on the main actor.
@MainActor
final class AttachmentVoicePlayer: NSObject, ObservableObject {
    @Published private(set) var isPlaying = false
    @Published private(set) var positionMilliseconds: Int64 = 0
    @Published private(set) var durationMilliseconds: Int64 = 0
    /// Play as soon as the file is loaded.
    var pendingPlay = false

    private var player: AVAudioPlayer?
    private var ticker: Task<Void, Never>?

    func play(_ fileURL: URL) {
        pendingPlay = false
        // A note being recorded: the playback category would stop its recorder.
        guard !AVAudioRecorderCapture.isRecording else { return }
        if player?.url != fileURL {
            stop()
            do {
                try AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
                try AVAudioSession.sharedInstance().setActive(true)
                let player = try AVAudioPlayer(contentsOf: fileURL)
                player.delegate = self
                player.prepareToPlay()
                self.player = player
                durationMilliseconds = Int64(player.duration * 1000)
            } catch {
                return
            }
        }
        guard let player else { return }
        player.play()
        isPlaying = true
        ticker?.cancel()
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(250))
                guard let self, let player = self.player else { return }
                self.positionMilliseconds = Int64(player.currentTime * 1000)
            }
        }
    }

    func pause() {
        player?.pause()
        isPlaying = false
        ticker?.cancel()
        ticker = nil
    }

    func stop() {
        player?.stop()
        player = nil
        isPlaying = false
        positionMilliseconds = 0
        ticker?.cancel()
        ticker = nil
        // The session is the recorder's now if a note records.
        guard !AVAudioRecorderCapture.isRecording else { return }
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}

extension AttachmentVoicePlayer: AVAudioPlayerDelegate {
    nonisolated func audioPlayerDidFinishPlaying(_: AVAudioPlayer, successfully _: Bool) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.isPlaying = false
            self.positionMilliseconds = 0
            self.ticker?.cancel()
            self.ticker = nil
            self.player?.currentTime = 0
        }
    }
}
