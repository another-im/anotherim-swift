import AnotherModels
import AnotherModelsFixtures
import Foundation
@testable import LockCore
import Testing

/// The PIN's rules, as anotherim-js `state/app-lock.ts` has them.
struct PinPolicyTests {
    @Test func predictablePinsAreRefusedAsTheWebClientDoes() {
        for pin in ["000000", "999999", "123456", "654321", "012345", "890123", "210987"] {
            #expect(PinPolicy.problem(pin) == .predictable, "\(pin)")
        }
        #expect(PinPolicy.problem("12345") == .length)
        #expect(PinPolicy.problem("1234567") == .length)
        #expect(PinPolicy.problem("12a456") == .digits)
        for pin in ["135790", "482913", "112233"] {
            #expect(PinPolicy.problem(pin) == nil, "\(pin)")
        }
    }

    @Test func noWaitForTwoMissesThenItDoublesToFifteenMinutes() {
        #expect((0...9).map { PinPolicy.waitAfter(failures: $0) } == [0, 0, 0, 30, 60, 120, 240, 480, 900, 900])
        #expect(PinPolicy.waitAfter(failures: 1000) == 900)
    }

    @Test func aMissStartsTheWaitAndASuccessClearsIt() {
        let attempts = PinAttempts(defaults: UserDefaults(suiteName: UUID().uuidString) ?? .standard)
        let now = Date(timeIntervalSince1970: 1_000_000)
        for _ in 0..<3 { attempts.recordFailure(now: now) }
        #expect(attempts.failures == 3)
        #expect(attempts.remainingWait(now: now) == 30)
        #expect(attempts.remainingWait(now: now.addingTimeInterval(31)) == 0)
        attempts.recordSuccess()
        #expect(attempts.failures == 0)
        #expect(attempts.remainingWait(now: now) == 0)
    }
}

/// What the screen sent, and what the backend answers.
@MainActor
private final class Backend {
    var setUps: [String] = []
    var unlocks: [String] = []
    var resets = 0
    var setUpError: String?
    var unlockOutcome: (String) -> PinUnlockOutcome = { $0 == Fixtures.pin ? .opened : .refused("incorrect pin") }
    var biometryError: String?
    var splits = false

    var client: LockClient {
        LockClient(
            biometry: { .faceID },
            setUp: { pin in self.setUps.append(pin); return self.setUpError },
            unlock: { pin, onSplitting in
                self.unlocks.append(pin)
                if self.splits { onSplitting() }
                return self.unlockOutcome(pin)
            },
            unlockWithBiometry: { _ in self.biometryError },
            reset: { self.resets += 1; return nil }
        )
    }
}

@MainActor
struct LockModelTests {
    private let backend = Backend()
    private let defaults = UserDefaults(suiteName: UUID().uuidString) ?? .standard
    private var now = Date(timeIntervalSince1970: 1_000_000)

    private func model(_ mode: LockModel.Mode) -> LockModel {
        let clock = now
        return LockModel(mode: mode, client: backend.client, attempts: PinAttempts(defaults: defaults), now: { clock })
    }

    private func type(_ pin: String, into model: LockModel) async {
        model.type(pin)
        await model.submission?.value
    }

    @Test func settingUpTakesTheSamePinTwice() async {
        let model = model(.setUp)
        #expect(model.prompt == .create)
        #expect(model.biometry == nil)
        await type(Fixtures.pin, into: model)
        #expect(model.prompt == .confirm)
        #expect(model.pin.isEmpty)
        await type(Fixtures.pin, into: model)
        #expect(backend.setUps == [Fixtures.pin])
    }

    @Test func aWeakPinIsRefusedBeforeTheConfirmation() async {
        let model = model(.setUp)
        await type("123456", into: model)
        #expect(model.problem == .weak(.predictable))
        #expect(model.prompt == .create)
        #expect(model.refusals == 1)
    }

    @Test func aDifferentSecondPinStartsOver() async {
        let model = model(.setUp)
        await type(Fixtures.pin, into: model)
        await type("246801", into: model)
        #expect(model.problem == .mismatch)
        #expect(model.prompt == .create)
        #expect(backend.setUps.isEmpty)
    }

    @Test func aFailedSetupStartsOverWithTheReason() async {
        backend.setUpError = "disk full"
        let model = model(.setUp)
        await type(Fixtures.pin, into: model)
        await type(Fixtures.pin, into: model)
        #expect(model.problem == .other("disk full"))
        #expect(model.prompt == .create)
    }

    @Test func onlyDigitsGoInAndTheSixthSendsThePin() async {
        let model = model(.unlock)
        model.type("1a3-5")
        #expect(model.pin == "135")
        #expect(model.submission == nil)
        await type("13579012", into: model)
        #expect(backend.unlocks == ["135790"])
    }

    @Test func missesCountAndTheThirdBringsAWait() async {
        let model = model(.unlock)
        for _ in 1...2 {
            await type("000001", into: model)
            #expect(model.problem == .wrongPin)
        }
        await type("000001", into: model)
        #expect(model.problem == .wait(seconds: 30))
        #expect(model.refusals == 3)

        // While it runs, nothing goes out, the right PIN neither.
        await type(Fixtures.pin, into: model)
        #expect(backend.unlocks.count == 3)
        #expect(model.problem == .wait(seconds: 30))
    }

    @Test func anOpeningClearsTheMisses() async {
        let model = model(.unlock)
        await type("000001", into: model)
        await type(Fixtures.pin, into: model)
        #expect(PinAttempts(defaults: defaults).failures == 0)
    }

    @Test func aCancelledFaceIDIsNoMissAndSaysNothing() async {
        backend.unlockOutcome = { _ in .notPresent("") }
        let model = model(.unlock)
        await type(Fixtures.pin, into: model)
        #expect(model.problem == nil)
        #expect(model.refusals == 0)
        #expect(PinAttempts(defaults: defaults).failures == 0)
    }

    @Test func theSplitIsShownOnlyWhileItRuns() async {
        backend.splits = true
        backend.unlockOutcome = { _ in .refused("stop") }
        let model = model(.unlock)
        await type(Fixtures.pin, into: model)
        #expect(!model.isSplitting)
    }

    @Test func faceIDIsOfferedOnceByItselfAndACancelSaysNothing() async {
        backend.biometryError = ""
        let model = model(.unlock)
        #expect(model.biometry == .faceID)
        await model.promptBiometryOnce()
        await model.promptBiometryOnce()
        #expect(model.problem == nil)

        backend.biometryError = "Face ID is locked"
        await model.unlockWithBiometry()
        #expect(model.problem == .other("Face ID is locked"))
    }

    @Test func forgettingThePinResetsAndClearsTheMisses() async {
        let model = model(.unlock)
        await type("000001", into: model)
        await model.reset()
        #expect(backend.resets == 1)
        #expect(PinAttempts(defaults: defaults).failures == 0)
    }
}
