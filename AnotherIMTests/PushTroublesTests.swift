import Foundation
import XCTest
@testable import AnotherIM

@MainActor
final class PushTroublesTests: XCTestCase {
    private let ann = try! BareJID("ann@example.org") // swiftlint:disable:this force_try
    private let bob = try! BareJID("bob@example.net") // swiftlint:disable:this force_try
    private var support = "supported"
    private var targets: [JSONValue] = []
    private var hasToken = true
    private var isOn = true
    private var clock = Date(timeIntervalSince1970: 1_800_000_000)
    private var asked: [BareJID] = []
    private var reads = 0
    private var onLookAgain: () -> Void = {}

    private func makeTroubles() -> PushTroubles {
        PushTroubles(
            now: { self.clock },
            sleep: { [weak self] wait in
                // the look's wait passes at once, the answer's never by itself
                guard wait == 10 else { return try await Task.sleep(for: .seconds(60)) }
                self?.onLookAgain()
            },
            read: { _ in
                self.reads += 1
                guard self.isOn else { return nil }
                let targets = self.targets.map { PushTroubles.Standing.Target(TackyTypes.PushTargetState(fromWire: $0), callsNode: "c0de") }
                return .init(support: self.support, targets: targets, hasToken: self.hasToken)
            },
            askAgain: { self.asked.append($0) }
        )
    }

    private func target(_ state: String, definitive: Bool = true, reason: String = "Not allowed here", isPublic: Bool = false, isCalls: Bool = false) -> JSONValue {
        var row: TackyArgs = [
            "serviceJid": "push.another.im", "node": isCalls ? "c0de" : "a1b2", "public": .bool(isPublic), "sealedMentions": false, "state": .string(state)
        ]
        if state == "refused" {
            row["step"] = "enable"
            row["condition"] = "forbidden"
            row["definitive"] = .bool(definitive)
            row["reason"] = .string(reason)
        }
        return .object(row)
    }

    private func refused(step: String = "enable", definitive: Bool = true, isPublic: Bool = false) -> XMPPEvent {
        XMPPEvent(TackyEvent(module: "push", name: "Refused", args: [
            "acc": .string(ann.rawValue), "condition": "forbidden", "definitive": .bool(definitive), "public": .bool(isPublic),
            "reason": "Not allowed here", "retry": 0, "serviceJid": "push.another.im", "step": .string(step)
        ]))
    }

    private var accepted: XMPPEvent {
        XMPPEvent(TackyEvent(module: "push", name: "Accepted", args: ["acc": .string(ann.rawValue), "public": true, "serviceJid": "push.another.im"]))
    }

    func testARefusalForGoodShowsUntilTheServerTakesIt() async {
        let troubles = makeTroubles()
        targets = [target("refused")]
        troubles.handle(refused())
        await settle()
        XCTAssertEqual(troubles.troubles, [ann: .refused(reason: "Not allowed here")])
        targets = [target("registered")]
        troubles.handle(accepted)
        await settle()
        XCTAssertEqual(troubles.troubles, [:])
    }

    func testARefusalThatMayPassIsSilentForTenMinutes() async {
        let troubles = makeTroubles()
        targets = [target("refused", definitive: false)]
        for minutes in [0.0, 0.5, 2.5, 9.9] {
            clock = Date(timeIntervalSince1970: 1_800_000_000 + minutes * 60)
            troubles.handle(refused(definitive: false))
            await settle()
            XCTAssertEqual(troubles.troubles, [:], "\(minutes) min")
        }
        // libtacky's own next try, 30 s, 2 and 8 minutes after the first
        clock = Date(timeIntervalSince1970: 1_800_000_000 + 10.5 * 60)
        troubles.handle(refused(definitive: false))
        await settle()
        XCTAssertEqual(troubles.troubles, [ann: .refused(reason: "Not allowed here")])
    }

    func testAnAcceptanceStartsTheTenMinutesAnew() async {
        let troubles = makeTroubles()
        targets = [target("refused", definitive: false)]
        troubles.look(ann)
        await settle()
        targets = [target("registered")]
        troubles.look(ann)
        await settle()
        clock += 3600
        targets = [target("refused", definitive: false)]
        troubles.look(ann)
        await settle()
        XCTAssertEqual(troubles.troubles, [:])
    }

    func testTheCallsRegistrationAloneHasItsOwnTrouble() async {
        let troubles = makeTroubles()
        targets = [target("registered"), target("refused", reason: "No calls", isCalls: true)]
        troubles.look(ann)
        await settle()
        XCTAssertEqual(troubles.troubles, [ann: .callsRefused(reason: "No calls")])
        // both refused: the messages' one, whichever comes first
        targets = [target("refused", reason: "No calls", isCalls: true), target("refused")]
        troubles.look(ann)
        await settle()
        XCTAssertEqual(troubles.troubles, [ann: .refused(reason: "Not allowed here")])
        // the messages went through, the calls not answered yet: refused as they were
        targets = [target("registered"), target("pending", isCalls: true)]
        troubles.look(ann)
        await settle()
        XCTAssertEqual(troubles.troubles, [ann: .callsRefused(reason: "No calls")])
        targets = [target("registered"), target("registered", isCalls: true)]
        troubles.look(ann)
        await settle()
        XCTAssertEqual(troubles.troubles, [:])
    }

    /// a refusal of the calls that may pass has ten minutes of its own
    func testTheMessagesAndTheCallsAreTimedApart() async {
        let troubles = makeTroubles()
        targets = [target("refused", definitive: false), target("registered", isCalls: true)]
        troubles.look(ann)
        await settle()
        clock += 660
        targets = [target("registered"), target("refused", definitive: false, isCalls: true)]
        troubles.look(ann)
        await settle()
        XCTAssertEqual(troubles.troubles, [:])
        clock += 660
        troubles.look(ann)
        await settle()
        XCTAssertEqual(troubles.troubles, [ann: .callsRefused(reason: "Not allowed here")])
    }

    /// after an unlock the targets are pending, and an acceptance then is not told
    func testTheLastAnswerStaysWhileTheTargetsArePending() async {
        let troubles = makeTroubles()
        targets = [target("refused")]
        troubles.look(ann)
        await settle()
        targets = [target("pending")]
        support = "unknown"
        var shown: [PushTrouble?] = []
        onLookAgain = {
            shown.append(troubles.troubles[self.ann])
            if shown.count == 3 {
                self.support = "supported"
                self.targets = [self.target("registered")]
            }
        }
        troubles.look(ann)
        await settle()
        XCTAssertEqual(shown, Array(repeating: .refused(reason: "Not allowed here"), count: 3))
        XCTAssertEqual(troubles.troubles, [:])
    }

    func testAServerThatNeverAnswersIsNotAskedForEver() async {
        let troubles = makeTroubles()
        targets = [target("pending")]
        troubles.look(ann)
        await settle()
        XCTAssertEqual(reads, 6)
        XCTAssertEqual(troubles.troubles, [:])
    }

    func testAServerWithoutPushIsToldOnlyWhereThereIsAToken() async {
        let troubles = makeTroubles()
        support = "unsupported"
        hasToken = false
        troubles.look(ann)
        await settle()
        XCTAssertEqual(troubles.troubles, [:])
        hasToken = true
        troubles.look(ann)
        await settle()
        XCTAssertEqual(troubles.troubles, [ann: .noPush])
        support = "unknown"
        troubles.look(ann)
        await settle()
        XCTAssertEqual(troubles.troubles, [ann: .noPush], "a new session, not answered yet")
        support = "supported"
        targets = [target("pending")]
        troubles.look(ann)
        await settle()
        XCTAssertEqual(troubles.troubles, [:])
    }

    /// `target_states` does not list a target whose register command was refused
    func testARefusedRegisterCommandIsKeptFromItsEvent() async {
        let troubles = makeTroubles()
        troubles.handle(refused(step: "register", isPublic: true))
        await settle()
        XCTAssertEqual(troubles.troubles, [ann: .refused(reason: "Not allowed here")])
        targets = [target("registered", isPublic: true)]
        troubles.look(ann)
        await settle()
        XCTAssertEqual(troubles.troubles, [:])
    }

    /// the day's renewal refused, the registration made before still good
    func testARefusedRenewalOfAStandingRegistrationIsSilent() async {
        let troubles = makeTroubles()
        targets = [target("registered", isPublic: true)]
        troubles.handle(refused(step: "register", isPublic: true))
        await settle()
        XCTAssertEqual(troubles.troubles, [:])
    }

    func testAnAccountTurnedOffHasNoTrouble() async {
        let troubles = makeTroubles()
        targets = [target("refused")]
        troubles.look(ann)
        await settle()
        isOn = false
        troubles.forget(ann)
        troubles.handle(refused())
        await settle()
        XCTAssertEqual(troubles.troubles, [:])
    }

    func testTryAgainAsksOnceUntilAnAnswer() async {
        let troubles = makeTroubles()
        targets = [target("refused")]
        troubles.tryAgain([ann])
        troubles.tryAgain([ann])
        await settle()
        XCTAssertEqual(asked, [ann])
        XCTAssertEqual(troubles.asking, [ann])
        troubles.handle(refused())
        XCTAssertEqual(troubles.asking, [])
    }

    func testOneWarningForEveryAccount() {
        let words = { PushTroubleWords($0, accounts: [self.ann, self.bob]) }
        let messages = "Messages may not arrive while another.im is closed"
        let calls = "Calls may not arrive while another.im is closed"
        XCTAssertNil(words([:]))
        XCTAssertEqual(words([ann: .noPush]), .init(title: messages, line: "The server of ann@example.org has no push notifications"))
        XCTAssertEqual(
            words([ann: .noPush, bob: .noPush]),
            .init(title: messages, line: "The servers of ann@example.org, bob@example.net have no push notifications")
        )
        XCTAssertEqual(
            words([ann: .refused(reason: "No"), bob: .refused(reason: "Never")]),
            .init(title: messages, line: "The server of ann@example.org refused notifications: No", refused: [ann, bob])
        )
        XCTAssertEqual(
            words([ann: .noPush, bob: .refused(reason: "Never")]),
            .init(title: messages, line: "The server of bob@example.net refused notifications: Never", refused: [bob])
        )
        XCTAssertEqual(
            words([bob: .callsRefused(reason: "Never")]),
            .init(title: calls, line: "The server of bob@example.net refused call notifications: Never", refused: [bob])
        )
        // messages before calls, and Try again asks for both
        XCTAssertEqual(
            words([ann: .callsRefused(reason: "Never"), bob: .refused(reason: "No")]),
            .init(title: messages, line: "The server of bob@example.net refused notifications: No", refused: [ann, bob])
        )
        XCTAssertEqual(
            words([ann: .callsRefused(reason: "Never"), bob: .noPush]),
            .init(title: messages, line: "The server of bob@example.net has no push notifications")
        )
        XCTAssertNil(PushTroubleWords([ann: .noPush], accounts: []), "an account that is off")
    }

    func testTheAccountsPageAsksForThatAccountAlone() {
        XCTAssertEqual(
            PushTroubleWords(.refused(reason: "No"), account: ann),
            .init(title: "Messages may not arrive while another.im is closed", line: "The server refused notifications: No", refused: [ann])
        )
        XCTAssertEqual(
            PushTroubleWords(.callsRefused(reason: "No"), account: ann),
            .init(title: "Calls may not arrive while another.im is closed", line: "The server refused call notifications: No", refused: [ann])
        )
        XCTAssertEqual(PushTroubleWords(.noPush, account: ann).refused, [])
    }
}

/// Try again over the fake backend, on an account of our own server and on another's
extension TieredPinGateTests {
    func testTryAgainDeclaresTheRefusedTargetAgain() async throws {
        for key in ["push.declaredToken.regular", "push.declaredToken.voIP"] {
            let declared = UserDefaults.standard.string(forKey: key)
            addTeardownBlock { UserDefaults.standard.set(declared, forKey: key) }
        }
        let acc = "me@another.im"
        let presence = FakePresence()
        presence.key = Data(repeating: 0x42, count: 32)
        let (env, transport) = environment(TieredStore(status: "locked", split: false), presence)
        let answer = transport.onSend
        transport.onSend = { [weak transport] frame in
            guard let transport, let token = frame.token else { return }
            switch "\(frame.module) \(frame.method)" {
            case "account list": transport.answer(token, [.string(acc)])
            case "account get": transport.answer(token, ["jid": .string(acc), "enabled": true])
            case "push set_target": transport.answer(token, "")
            case "push supported": transport.answer(token, "supported")

            case "push target_states":
                transport.answer(token, [
                    ["serviceJid": "push.another.im", "node": "a1b2", "public": false, "sealedMentions": false, "state": "registered"],
                    [
                        "serviceJid": "push.another.im", "node": "c0de", "public": false, "sealedMentions": false, "state": "refused",
                        "step": "enable", "condition": "forbidden", "reason": "Not allowed here", "definitive": true
                    ]
                ])

            default: answer?(frame)
            }
        }
        await env.bootstrap()
        _ = await env.unlockWithDevice()
        await env.registerPushToken(Data([0xA1, 0xB2]))
        await env.registerVoIPPushToken(Data([0xC0, 0xDE]))
        let account = try BareJID(acc)
        let refused: [BareJID: PushTrouble] = [account: .callsRefused(reason: "Not allowed here")]
        for _ in 0 ..< 500 where env.pushTroubles.troubles != refused { await settle() }
        XCTAssertEqual(env.pushTroubles.troubles, refused)

        transport.clear()
        env.pushTroubles.tryAgain([account])
        await waitUntil { transport.calls("push", "set_target").count == 2 }
        // libtacky sends no enable again for the one that stands (push.tcl Declare)
        XCTAssertEqual(transport.calls("push", "set_target").map { $0.args["node"] }, ["a1b2", "c0de"])
    }

    /// what the Debug page shows and copies
    func testTheTokensAreKeptWholeAndTheCallTokenGoesWhenInvalidated() async {
        let env = AppEnvironment.makeForTesting(transport: FakeTransport())
        XCTAssertNil(env.regularPushTokenHex)
        XCTAssertNil(env.voIPPushTokenHex)
        await env.registerPushToken(Data(repeating: 0x0A, count: 32))
        await env.registerVoIPPushToken(Data(repeating: 0xB0, count: 32))
        XCTAssertEqual(env.regularPushTokenHex, String(repeating: "0a", count: 32))
        XCTAssertEqual(env.voIPPushTokenHex, String(repeating: "b0", count: 32))
        await env.invalidateVoIPPushToken()
        XCTAssertNil(env.voIPPushTokenHex)
        XCTAssertNotNil(env.regularPushTokenHex)
    }
}
