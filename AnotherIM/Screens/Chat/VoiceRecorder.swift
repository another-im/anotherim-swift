import AVFoundation
import Foundation

/// The microphone's side of a voice note: opens it, writes the file, stops.
/// `AVAudioRecorderCapture` in the app, a fake in the tests (the simulator
/// has no microphone to press).
@MainActor
protocol VoiceCapture: AnyObject {
    /// Open the microphone and start writing to `url`; throws with the system's reason.
    func start(writingTo url: URL) throws
    /// Stop and close the file; the seconds of sound it holds, which the
    /// wall clock is not (a recorder the system paused wrote nothing). The
    /// audio session is handed back unless `releasingSession` is false: a
    /// call's session is not the note's to close.
    func stop(releasingSession: Bool) -> TimeInterval
    /// The system took the microphone (a phone call, Siri, another app).
    var onInterrupted: @MainActor () -> Void { get set }
}

/// The record permission, as `CallPermissions` asks it for a call.
@MainActor
protocol MicrophoneAccess {
    var status: AVAudioApplication.recordPermission { get }
    func request() async -> Bool
}

struct SystemMicrophoneAccess: MicrophoneAccess {
    var status: AVAudioApplication.recordPermission {
        AVAudioApplication.shared.recordPermission
    }

    func request() async -> Bool {
        await AVAudioApplication.requestRecordPermission()
    }
}

/// Hold-to-record (anotherim-js `views/composer.ts` and
/// `state/voice-recorder.ts`, Telegram's gesture): a press on the mic
/// records; slid up past `lockDistance` the recording locks and the hands
/// are free (the mic becomes Send, a bin beside it cancels); slid left past
/// `cancelDistance` it is thrown away; let go, it is sent. Under
/// `minimumDuration` a press is a tap, which says how to record instead.
///
/// The first press asks for the microphone and records nothing: the
/// system's prompt takes the finger away, so the press that follows the
/// answer is the one that records, as web's does after its prompt.
///
/// AAC in MPEG-4 (`.m4a`, audio/mp4) rather than web's Ogg Opus:
/// AVAudioRecorder writes no Opus container, and every client this app
/// meets plays AAC (Conversations, Dino, Monal, Siskin and web's
/// `<aim-voice-note>`), while iOS itself plays no Ogg.
@MainActor
final class VoiceRecorder: ObservableObject {
    enum Phase: Equatable {
        case idle
        /// The microphone prompt is up.
        case asking
        case recording(locked: Bool)
    }

    /// How far up a held press slides to lock the recording, and how far left to throw it away (web's LOCK_PX, CANCEL_PX).
    static let lockDistance: CGFloat = 56
    static let cancelDistance: CGFloat = 96
    /// Under this a press is a tap on the button, not a note (web's MIN_NOTE_MS).
    static let minimumDuration: TimeInterval = 0.5

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var startedAt: Date?
    /// 0...1 of the way up to the lock, for the hint over the button.
    @Published private(set) var lift: CGFloat = 0
    /// A line under the composer: how to record after a tap, or why it could not.
    @Published var notice: String?

    /// A finished note: the file (the receiver owns it now) and its length in milliseconds.
    var onRecorded: @MainActor (URL, Int64) -> Void = { _, _ in }
    /// Whether a call holds the microphone: no note is recorded over it,
    /// and a note stopped under one leaves the audio session to the call.
    var isInCall: @MainActor () -> Bool = { false }

    private let capture: any VoiceCapture
    private let access: any MicrophoneAccess
    private let now: @MainActor () -> Date
    private let directory: URL
    private var fileURL: URL?

    init(
        capture: (any VoiceCapture)? = nil,
        access: any MicrophoneAccess = SystemMicrophoneAccess(),
        now: @escaping @MainActor () -> Date = { Date() },
        directory: URL = FileManager.default.temporaryDirectory
    ) {
        self.capture = capture ?? AVAudioRecorderCapture()
        self.access = access
        self.now = now
        self.directory = directory
        self.capture.onInterrupted = { [weak self] in self?.interrupt() }
    }

    var isRecording: Bool {
        if case .recording = phase { return true }
        return false
    }

    var isLocked: Bool {
        phase == .recording(locked: true)
    }

    // MARK: - The press

    /// A finger came down on the mic. Once locked the button is Send, which
    /// sends on the lift (`release`), as web's pointer-up does, not on the
    /// touch: a touch the system takes away sends nothing.
    func press() {
        guard phase == .idle else { return }
        notice = nil
        begin(locked: false)
    }

    /// The finger moved, by `translation` from where it came down.
    func drag(_ translation: CGSize) {
        guard phase == .recording(locked: false) else { return }
        if -translation.height >= Self.lockDistance {
            lift = 0
            phase = .recording(locked: true)
        } else if -translation.width >= Self.cancelDistance {
            finish(send: false)
        } else {
            lift = min(1, max(0, -translation.height) / Self.lockDistance)
        }
    }

    /// The finger lifted: an unlocked note is sent; the finger that locked
    /// one lifts with nothing sent, and the next lift (Send's) sends it.
    /// `fromSend`: this touch came down on Send, a locked note's button.
    func release(fromSend: Bool = false) {
        switch phase {
        case .recording(locked: false):
            finish(send: true)

        case .recording(locked: true):
            if fromSend { finish(send: true) }

        case .idle, .asking:
            break
        }
    }

    /// The system took the touch away (an alert, a call): an unlocked note is
    /// thrown away, as web's pointercancel does.
    func abandonPress() {
        guard phase == .recording(locked: false) else { return }
        finish(send: false)
    }

    /// VoiceOver's activation, and web's keyboard press: a locked recording
    /// at once, and the next activation sends it.
    func toggleHandsFree() {
        switch phase {
        case .idle:
            notice = nil
            begin(locked: true)

        case .recording:
            finish(send: true)

        case .asking:
            break
        }
    }

    /// The bin: the note is deleted.
    func cancel() {
        guard isRecording else { return }
        finish(send: false)
    }

    /// The composer went away (another page over the chat, the block gate,
    /// the selection bar): the note is deleted, and a locked one, which the
    /// hands had let go of, says so where the composer comes back.
    func dismiss() {
        guard isRecording else { return }
        let wasLocked = isLocked
        finish(send: false)
        if wasLocked {
            notice = String(localized: "Chat.voice.discarded", defaultValue: "The voice message was deleted: the chat was left while it recorded.")
        }
    }

    /// The calls changed: one gone live takes the microphone.
    func callsChanged() {
        guard isRecording, isInCall() else { return }
        interrupt()
    }

    /// The microphone was taken: a call went live (ours, which shares the
    /// audio session and would be recorded into the note), or the system
    /// interrupted (the phone, Siri). A held note is thrown away, as a lost
    /// touch is; a locked one is sent with what it holds, so minutes of talk
    /// are not lost to a ringing phone.
    func interrupt() {
        switch phase {
        case .recording(locked: false):
            finish(send: false)

        case .recording(locked: true):
            finish(send: true)

        case .idle, .asking:
            break
        }
    }

    // MARK: - Recording

    private func begin(locked: Bool) {
        if isInCall() {
            notice = String(localized: "Chat.voice.inCall", defaultValue: "A voice message cannot be recorded during a call.")
            return
        }
        switch access.status {
        case .granted:
            break

        case .undetermined:
            phase = .asking
            Task { [weak self] in
                guard let self else { return }
                let granted = await access.request()
                guard phase == .asking else { return }
                phase = .idle
                notice = granted ? Self.holdHint : Self.deniedText
            }
            return

        default:
            notice = Self.deniedText
            return
        }
        let url = directory.appendingPathComponent("voice-\(UUID().uuidString).m4a")
        do {
            try capture.start(writingTo: url)
        } catch {
            try? FileManager.default.removeItem(at: url)
            notice = String(
                localized: "Chat.voice.failed",
                defaultValue: "The voice message could not be recorded: \(error.localizedDescription)"
            )
            return
        }
        fileURL = url
        startedAt = now()
        lift = 0
        phase = .recording(locked: locked)
    }

    private func finish(send: Bool) {
        let elapsed = capture.stop(releasingSession: !isInCall())
        let url = fileURL
        fileURL = nil
        startedAt = nil
        lift = 0
        phase = .idle
        guard let url else { return }
        guard send, elapsed >= Self.minimumDuration else {
            try? FileManager.default.removeItem(at: url)
            // Let go at once: a tap, which says how to record.
            if send { notice = Self.holdHint }
            return
        }
        onRecorded(url, Int64((elapsed * 1000).rounded()))
    }

    static var holdHint: String {
        String(localized: "Chat.voice.holdHint", defaultValue: "Hold to record a voice message")
    }

    static var deniedText: String {
        String(
            localized: "Chat.voice.denied",
            defaultValue: "Microphone access is off. Allow it in Settings to record voice messages."
        )
    }
}

/// AVAudioRecorder writing AAC, mono, 48 kbit/s (web's voice bitrate) into
/// an `.m4a`; the audio session is the recorder's while it runs and handed
/// back after, so music paused for it resumes.
@MainActor
final class AVAudioRecorderCapture: VoiceCapture {
    /// Whether a note is being recorded: a voice note played meanwhile
    /// would switch the session to playback and cut it
    /// (`AttachmentVoicePlayer`).
    private(set) static var isRecording = false

    var onInterrupted: @MainActor () -> Void = {}

    private var recorder: AVAudioRecorder?
    private var interruptions: (any NSObjectProtocol)?

    func start(writingTo url: URL) throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetoothHFP])
        try session.setActive(true)
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: 44_100,
            AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: 48_000
        ]
        do {
            let recorder = try AVAudioRecorder(url: url, settings: settings)
            guard recorder.record() else {
                throw CocoaError(.fileWriteUnknown)
            }
            self.recorder = recorder
        } catch {
            try? session.setActive(false, options: .notifyOthersOnDeactivation)
            throw error
        }
        Self.isRecording = true
        // The system pauses the recorder for a call or Siri and says so only here.
        interruptions = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification, object: session, queue: .main
        ) { [weak self] note in
            let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            let type = raw.flatMap { AVAudioSession.InterruptionType(rawValue: $0) }
            guard type == .began else { return }
            Task { @MainActor [weak self] in
                self?.onInterrupted()
            }
        }
    }

    func stop(releasingSession: Bool) -> TimeInterval {
        guard let recorder else { return 0 }
        // Read before `stop()`, which sets it back to 0.
        var seconds = recorder.currentTime
        recorder.stop()
        self.recorder = nil
        Self.isRecording = false
        if let interruptions { NotificationCenter.default.removeObserver(interruptions) }
        interruptions = nil
        if seconds <= 0, let file = try? AVAudioFile(forReading: recorder.url) {
            // Paused by an interruption the recorder may say 0: the file says how long.
            seconds = Double(file.length) / file.fileFormat.sampleRate
        }
        if releasingSession {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
        return seconds
    }
}
