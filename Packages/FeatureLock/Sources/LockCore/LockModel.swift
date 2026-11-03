import AnotherModels
import Foundation
import Observation

/// The gate over the backend's keyring (TACKY-MIGRATION.md §8.2). The
/// device's own lock opens the app: setting up encrypts the store under
/// the device's keys behind one system prompt, and unlocking is that
/// prompt again, put up by itself. A PIN of the app's own -- typed twice
/// when it is made -- is an extra the person turns on in Settings (`change`),
/// and the setup's only lock on a device without a passcode; the PIN goes
/// out by itself once six digits are in.
@MainActor
@Observable
public final class LockModel {
    public enum Mode: Sendable {
        /// A new store. `change`: a new PIN for an open one, from Settings.
        case setUp, unlock, change
    }

    /// What the screen asks for.
    public enum Prompt: Equatable, Sendable {
        case enter, create, confirm
    }

    /// Why the last try did not open.
    public enum Problem: Equatable, Sendable {
        case wrongPin
        /// The second PIN of a setup was not the first.
        case mismatch
        case weak(PinProblem)
        /// Too many misses; the next try is taken in this many seconds.
        case wait(seconds: Int)
        /// The backend's or the system's words.
        case other(String)
    }

    public let mode: Mode
    /// What the system's prompt asks with; nil for the passcode alone.
    public let biometry: Biometry?
    /// Whether this screen takes a PIN: an unlock where the person turned
    /// one on, a setup on a device that cannot ask for its owner, a change.
    public let usesPin: Bool
    /// A change's new PIN is set: the sheet closes.
    public private(set) var isDone = false
    public private(set) var pin = ""
    public private(set) var prompt: Prompt
    public private(set) var problem: Problem?
    public private(set) var isBusy = false
    /// A store from before the two tiers is being split: every account's
    /// store is re-encrypted, which takes a moment.
    public private(set) var isSplitting = false
    /// Goes up on every refusal, for the screen to shake and buzz on.
    public private(set) var refusals = 0

    private let client: LockClient
    private let attempts: PinAttempts
    private let now: () -> Date
    private var firstPin: String?
    private var systemTried = false
    /// The submission six digits started, for the tests to wait on.
    private(set) var submission: Task<Void, Never>?

    public init(mode: Mode, client: LockClient, attempts: PinAttempts = PinAttempts(), now: @escaping () -> Date = Date.init) {
        self.mode = mode
        self.client = client
        self.attempts = attempts
        self.now = now
        biometry = client.biometry()
        switch mode {
        case .unlock: usesPin = client.needsPin()
        case .setUp: usesPin = !client.canAskForThePerson()
        case .change: usesPin = true
        }
        prompt = mode == .unlock ? .enter : .create
    }

    /// What the field holds now: digits only, at most six; the sixth sends it.
    public func type(_ text: String) {
        guard !isBusy else { return }
        pin = String(text.filter { $0.isASCII && $0.isNumber }.prefix(PinPolicy.length))
        guard pin.count == PinPolicy.length else { return }
        submission = Task { await submit() }
    }

    /// The system's prompt, then the device's keys: an unlock without the
    /// PIN, or a setup without one (on a device without a passcode, "Not
    /// Now" to the PIN). A cancelled prompt says nothing.
    public func openWithSystem() async {
        guard !isBusy, mode == .setUp || (mode == .unlock && !usesPin) else { return }
        isBusy = true
        problem = nil
        let error = mode == .setUp
            ? await client.setUp(nil)
            : await client.unlockWithSystem { [weak self] in self?.isSplitting = true }
        isBusy = false
        isSplitting = false
        switch error {
        case nil: attempts.recordSuccess()
        case let text? where !text.isEmpty: refuse(.other(text))
        default: break
        }
    }

    /// The one automatic prompt when the screen first shows, where no PIN
    /// is asked for.
    public func promptOnce() async {
        guard !systemTried, !usesPin, mode != .change else { return }
        systemTried = true
        await openWithSystem()
    }

    /// "Forgot PIN?": the store and every account here go, and the app
    /// starts over at the PIN setup.
    public func reset() async {
        guard mode == .unlock, !isBusy else { return }
        isBusy = true
        let error = await client.reset()
        isBusy = false
        if let error {
            refuse(.other(error))
        } else {
            attempts.recordSuccess()
        }
    }

    private func submit() async {
        switch mode {
        case .unlock: await unlock()
        case .setUp, .change: await setUp()
        }
    }

    private func setUp() async {
        guard let firstPin else {
            if let weakness = PinPolicy.problem(pin) {
                refuse(.weak(weakness))
            } else {
                firstPin = pin
                pin = ""
                prompt = .confirm
                problem = nil
            }
            return
        }
        guard firstPin == pin else {
            startSetUpOver(.mismatch)
            return
        }
        isBusy = true
        let error = await client.setUp(pin)
        isBusy = false
        if let error {
            // Nothing was encrypted; start over and say why.
            startSetUpOver(.other(error))
        } else if mode == .change {
            isDone = true
        }
    }

    /// The PIN, unless a wait after misses is still running: a miss counts,
    /// an opening clears them.
    private func unlock() async {
        if let wait = waitProblem() {
            refuse(wait)
            return
        }
        isBusy = true
        let outcome = await client.unlock(pin) { [weak self] in self?.isSplitting = true }
        isBusy = false
        isSplitting = false
        switch outcome {
        case .opened:
            attempts.recordSuccess()

        case .refused:
            attempts.recordFailure(now: now())
            refuse(waitProblem() ?? .wrongPin)

        case .notPresent(let text) where text.isEmpty:
            // A cancelled sheet: not a miss, and nothing to say.
            pin = ""
            problem = nil

        case .notPresent(let text):
            refuse(.other(text))
        }
    }

    private func waitProblem() -> Problem? {
        let seconds = Int(attempts.remainingWait(now: now()).rounded(.up))
        return seconds > 0 ? .wait(seconds: seconds) : nil
    }

    private func startSetUpOver(_ reason: Problem) {
        firstPin = nil
        prompt = .create
        refuse(reason)
    }

    private func refuse(_ reason: Problem) {
        pin = ""
        problem = reason
        refusals += 1
    }
}
