import AVFoundation
import SwiftUI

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
