import AVFoundation
import Foundation
import Observation

/// A voice message being recorded: AAC in an `.m4a`, its length as it grows.
@MainActor
@Observable
final class VoiceRecorder {
    enum Phase: Equatable {
        case idle
        case recording
        /// Fixed: recording on with the finger up, Stop or Send to end it.
        case locked
    }

    private(set) var phase = Phase.idle
    private(set) var elapsed: TimeInterval = 0
    @ObservationIgnored private var recorder: AVAudioRecorder?
    @ObservationIgnored private var ticker: Task<Void, Never>?
    @ObservationIgnored private var file: URL?

    func start() async -> Bool {
        guard phase == .idle else { return false }
        #if os(iOS)
        guard await AVAudioApplication.requestRecordPermission() else { return false }
        try? AVAudioSession.sharedInstance().setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker])
        try? AVAudioSession.sharedInstance().setActive(true)
        #else
        guard await AVCaptureDevice.requestAccess(for: .audio) else { return false }
        #endif
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("voice-\(UUID().uuidString).m4a")
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: 24_000,
            AVNumberOfChannelsKey: 1,
            AVEncoderAudioQualityKey: AVAudioQuality.medium.rawValue
        ]
        guard let recorder = try? AVAudioRecorder(url: url, settings: settings), recorder.record() else { return false }
        self.recorder = recorder
        file = url
        phase = .recording
        elapsed = 0
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(200))
                guard let self, let recorder = self.recorder else { return }
                self.elapsed = recorder.currentTime
            }
        }
        return true
    }

    func lock() {
        if phase == .recording { phase = .locked }
    }

    /// Stop and hand over the file and its length; nil for one too short to send.
    func finish() -> (URL, TimeInterval)? {
        guard let recorder, let file else { return nil }
        let length = recorder.currentTime
        recorder.stop()
        reset()
        return length >= 0.5 ? (file, length) : nil
    }

    func cancel() {
        recorder?.stop()
        recorder?.deleteRecording()
        reset()
    }

    private func reset() {
        ticker?.cancel()
        recorder = nil
        file = nil
        phase = .idle
        elapsed = 0
        #if os(iOS)
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        #endif
    }
}
