import AnotherModels
import Foundation
import Observation

/// The six-digit gate over the backend's keyring (TACKY-MIGRATION.md §8.2):
/// setting up encrypts the store under the PIN, typed twice; unlocking
/// opens it with the PIN (the client asks for Face ID, Touch ID or the
/// passcode in the same go) or with Face ID / Touch ID alone. The PIN goes
/// out by itself once six digits are in.
@MainActor
@Observable
public final class LockModel {
    public enum Mode: Sendable {
        case setUp, unlock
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
    /// Face ID, Touch ID or Optic ID when unlocking can use it.
    public let biometry: Biometry?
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
    private var biometryTried = false
    /// The submission six digits started, for the tests to wait on.
    private(set) var submission: Task<Void, Never>?

    public init(mode: Mode, client: LockClient, attempts: PinAttempts = PinAttempts(), now: @escaping () -> Date = Date.init) {
        self.mode = mode
        self.client = client
        self.attempts = attempts
        self.now = now
        biometry = mode == .unlock ? client.biometry() : nil
        prompt = mode == .unlock ? .enter : .create
    }

    /// What the field holds now: digits only, at most six; the sixth sends it.
    public func type(_ text: String) {
        guard !isBusy else { return }
        pin = String(text.filter { $0.isASCII && $0.isNumber }.prefix(PinPolicy.length))
        guard pin.count == PinPolicy.length else { return }
        submission = Task { await submit() }
    }

    /// Face ID / Touch ID, then the device slot. A cancelled prompt says nothing.
    public func unlockWithBiometry() async {
        guard biometry != nil, !isBusy else { return }
        isBusy = true
        let error = await client.unlockWithBiometry { [weak self] in self?.isSplitting = true }
        isBusy = false
        isSplitting = false
        switch error {
        case nil: attempts.recordSuccess()
        case let text? where !text.isEmpty: refuse(.other(text))
        default: break
        }
    }

    /// The one automatic prompt when the unlock screen first shows.
    public func promptBiometryOnce() async {
        guard !biometryTried else { return }
        biometryTried = true
        await unlockWithBiometry()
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
        case .setUp: await setUp()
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
