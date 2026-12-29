import Foundation
import XCTest
@testable import AnotherIM

private func discoInfo(_ features: [String]) -> JSONValue {
    ["identities": [], "features": .array(features.map(JSONValue.string)), "forms": []]
}

/// Which way an account's push goes: our own, or push.another.im's public path.
@MainActor
final class PublicPushWayTests: XCTestCase {
    private let account = "Ann@example.org"
    private let key = "ann@example.org"
    private let node = "a1b2"
    private let module = "anotherimIOSprod"
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    private func makeAPI() async throws -> (TackyAPI, FakeTransport) {
        let (backend, transport) = try await makeBackend()
        return (TackyAPI(backend: backend), transport)
    }

    func testTheWayFollowsTheServersServices() {
        let push = PublicPush(tags: AppPushTags()) { _ in }
        XCTAssertEqual(push.way(of: "ann@another.im"), .own)
        XCTAssertEqual(push.way(of: "ann@guest.another.im"), .own)
        XCTAssertEqual(push.way(of: "ann@notanother.im"), .undecided)
        XCTAssertEqual(push.way(of: account), .undecided)
        push.note(services: [], account: account)
        XCTAssertEqual(push.way(of: account), .public)
        // an App Server of its own has no key for this app
        push.note(services: ["push.example.org"], account: account)
        XCTAssertEqual(push.way(of: account), .public)
    }

    func testAnOwnServerStandsThroughASweepThatMissesIt() async throws {
        let (api, transport) = try await makeAPI()
        transport.answerRequests { _ in discoInfo(["urn:xmpp:push:0", "https://ns.another.im/push/apush/0"]) }
        let push = PublicPush(tags: AppPushTags()) { _ in }
        push.note(services: ["Push.Another.im"], account: account)
        XCTAssertEqual(push.way(of: account), .undecided, "not before the server said whether it runs a mod_apush")
        await push.askServer(account, api: api)
        XCTAssertEqual(transport.last("disco", "info")?.args["jid"], .string(account))
        XCTAssertEqual(push.way(of: account), .own)
        await push.askServer(account, api: api)
        XCTAssertEqual(transport.calls("disco", "info").count, 1, "asked once a sweep")
        push.note(services: [], account: account)
        await push.askServer(account, api: api)
        XCTAssertEqual(push.way(of: account), .own)
        push.forget(account: account)
        XCTAssertEqual(push.way(of: account), .undecided)
    }

    func testAServerThatListsOurServiceWithoutAModApushGoesPublic() async throws {
        let (api, transport) = try await makeAPI()
        transport.answerRequests { _ in discoInfo(["urn:xmpp:push:0"]) }
        let push = PublicPush(tags: AppPushTags()) { _ in }
        push.note(services: ["push.another.im"], account: account)
        await push.askServer(account, api: api)
        XCTAssertEqual(push.way(of: account), .public)
        XCTAssertEqual(push.tags.own, [])
    }

    func testOnlyAServerThatListsOurServiceIsAsked() async throws {
        let (api, transport) = try await makeAPI()
        let push = PublicPush(tags: AppPushTags()) { _ in }
        push.note(services: ["push.another.im"], account: "ann@another.im")
        await push.askServer("ann@another.im", api: api)
        push.note(services: ["push.example.org"], account: account)
        await push.askServer(account, api: api)
        XCTAssertNil(transport.last("disco", "info"))
        XCTAssertEqual(push.way(of: "ann@another.im"), .own)
        XCTAssertEqual(push.way(of: account), .public)
    }

    /// the App Server took it today, or refused it a moment ago: the person's Try again goes all the same
    func testAskedByThePersonItGoesBeforeItsTime() async throws {
        let (api, transport) = try await makeAPI()
        transport.answerRequests { _ in "" }
        let push = PublicPush(tags: AppPushTags(), sleep: { _ in throw CancellationError() }, save: { _ in })
        push.note(services: [], account: account)
        try await push.register(account, node: node, module: module, api: api, now: start)
        let tag = push.tags.accounts[key]?.tag
        XCTAssertFalse(push.isDue(account, node: node, module: module, now: start))
        push.askAgain(account)
        XCTAssertTrue(push.isDue(account, node: node, module: module, now: start))
        XCTAssertEqual(push.tags.accounts[key]?.tag, tag)

        transport.onSend = { [weak transport] frame in
            if let token = frame.token { transport?.fail(token, "forbidden") }
        }
        do {
            try await push.register(account, node: node, module: module, api: api, now: start)
            XCTFail("refused")
        } catch {}
        XCTAssertFalse(push.isDue(account, node: node, module: module, now: start))
        push.askAgain(account)
        XCTAssertTrue(push.isDue(account, node: node, module: module, now: start))
    }

    func testAServerThatDoesNotAnswerIsAskedAgain() async throws {
        let (api, transport) = try await makeAPI()
        transport.onSend = { [weak transport] frame in
            guard let token = frame.token else { return }
            transport?.fail(token, "The entity did not describe itself (remote-server-timeout)")
        }
        var waits: [TimeInterval] = []
        let push = PublicPush(tags: AppPushTags(), sleep: { waits.append($0) }, save: { _ in })
        var asked: [String] = []
        push.retry = { asked.append($0) }
        push.note(services: ["push.another.im"], account: account)
        await push.askServer(account, api: api, now: start)
        XCTAssertEqual(push.way(of: account), .undecided)
        for _ in 0 ..< 100 where asked.isEmpty { await Task.yield() }
        XCTAssertEqual(waits, [60])
        XCTAssertEqual(asked, [key])
    }

    /// An older build took the server's services alone for the own way.
    func testAnAccountAnOlderBuildRegisteredTheOwnWayIsMovedOnce() async throws {
        let (api, transport) = try await makeAPI()
        transport.answerRequests { $0.method == "info" ? discoInfo(["urn:xmpp:push:0"]) : "" }
        var saved = AppPushTags(own: [key])
        let push = PublicPush(tags: saved) { saved = $0 }
        XCTAssertEqual(push.way(of: account), .undecided)
        await push.askServer(account, api: api)
        XCTAssertEqual(push.way(of: account), .public)

        let moved = try await push.register(account, node: node, module: module, envelopeKey: "S2V5", api: api, now: start)
        XCTAssertTrue(moved)
        XCTAssertEqual(
            transport.sentMethods.filter { $0.hasPrefix("push ") }, ["push remove_target", "push set_public_target"],
            "withdrawn first: the register command may be refused"
        )
        XCTAssertEqual(transport.last("push", "remove_target")?.args["node"], .string(node))
        XCTAssertEqual(saved.own, [])
        XCTAssertEqual(saved.accounts[key]?.node, node)

        let relaunched = PublicPush(tags: saved) { saved = $0 }
        relaunched.note(services: ["push.another.im"], account: account)
        await relaunched.askServer(account, api: api)
        XCTAssertEqual(relaunched.way(of: account), .public)
        let again = try await relaunched.register(account, node: node, module: module, envelopeKey: "S2V5", api: api, now: start)
        XCTAssertFalse(again)
        XCTAssertEqual(transport.calls("push", "remove_target").count, 1)
    }
}

/// Push over push.another.im's public path: when the register command runs,
/// and whose a tagged push is.
@MainActor
final class PublicPushTests: XCTestCase {
    private let account = "Ann@example.org"
    private let key = "ann@example.org"
    private let node = "a1b2"
    private let module = "anotherimIOSprod"
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    private func makeAPI() async throws -> (TackyAPI, FakeTransport) {
        let (backend, transport) = try await makeBackend()
        return (TackyAPI(backend: backend), transport)
    }

    func testItRegistersOnceADayAndForANewToken() async throws {
        let (api, transport) = try await makeAPI()
        transport.answerRequests { _ in "" }
        var saved = AppPushTags()
        let push = PublicPush(tags: AppPushTags()) { saved = $0 }

        let first = try await push.register(account, node: node, module: module, api: api, now: start)
        XCTAssertTrue(first)
        let tag = try XCTUnwrap(saved.accounts[key]?.tag)
        XCTAssertNotNil(tag.range(of: "^[A-Za-z0-9_-]{16,64}$", options: .regularExpression))
        XCTAssertEqual(
            transport.last("push", "set_public_target")?.args,
            ["acc": .string(account), "serviceJid": "push.another.im", "node": .string(node), "module": .string(module), "tag": .string(tag)]
        )

        let again = try await push.register(account, node: node, module: module, api: api, now: start.addingTimeInterval(3600))
        XCTAssertFalse(again)
        // kept over a relaunch
        let relaunched = PublicPush(tags: saved) { saved = $0 }
        XCTAssertFalse(relaunched.isDue(account, node: node, module: module, now: start.addingTimeInterval(3600)))
        XCTAssertTrue(relaunched.isDue(account, node: node, module: module, now: start.addingTimeInterval(PublicPush.renewal)))

        let renewed = try await relaunched.register(account, node: "c3d4", module: module, api: api, now: start)
        XCTAssertTrue(renewed)
        XCTAssertEqual(saved.accounts[key]?.tag, tag)
        XCTAssertEqual(saved.accounts[key]?.node, "c3d4")
        XCTAssertEqual(transport.calls("push", "set_public_target").count, 2)
    }

    func testARefusalIsWaitedOutLongerEachTime() async throws {
        let (api, transport) = try await makeAPI()
        transport.onSend = { [weak transport] frame in
            guard let token = frame.token else { return }
            transport?.fail(token, "Too many registrations (resource-constraint)")
        }
        let push = PublicPush(tags: AppPushTags()) { _ in }
        for (at, isNextDueAfter) in [(0.0, 60.0), (60, 120), (180, 240)] {
            let now = start.addingTimeInterval(at)
            do {
                _ = try await push.register(account, node: node, module: module, api: api, now: now)
                XCTFail("the refusal should have thrown")
            } catch {}
            XCTAssertFalse(push.isDue(account, node: node, module: module, now: now.addingTimeInterval(isNextDueAfter - 1)))
            XCTAssertTrue(push.isDue(account, node: node, module: module, now: now.addingTimeInterval(isNextDueAfter)))
        }
    }

    func testARefusalIsAskedAgainWhenItsWaitIsOver() async throws {
        let (api, transport) = try await makeAPI()
        transport.onSend = { [weak transport] frame in
            guard let token = frame.token else { return }
            transport?.fail(token, "Too many registrations (resource-constraint)")
        }
        var waits: [TimeInterval] = []
        var wake: CheckedContinuation<Void, Never>?
        let push = PublicPush(tags: AppPushTags(), sleep: { delay in
            waits.append(delay)
            await withCheckedContinuation { wake = $0 }
        }, save: { _ in })
        var asked: [String] = []
        push.retry = { asked.append($0) }

        do {
            _ = try await push.register(account, node: node, module: module, api: api, now: start)
            XCTFail("the refusal should have thrown")
        } catch {}
        for _ in 0 ..< 100 where wake == nil { await Task.yield() }
        XCTAssertEqual(waits, [60])
        XCTAssertEqual(asked, [], "not before the wait is over")
        XCTAssertFalse(push.isDue(account, node: node, module: module, now: start))
        wake?.resume()
        for _ in 0 ..< 100 where asked.isEmpty { await Task.yield() }
        XCTAssertEqual(asked, [key])
        XCTAssertTrue(push.isDue(account, node: node, module: module, now: start), "whatever the clock says")

        // the next refusal waits twice as long; an account turned off is not asked for
        wake = nil
        do {
            _ = try await push.register(account, node: node, module: module, api: api, now: start)
            XCTFail("the refusal should have thrown")
        } catch {}
        for _ in 0 ..< 100 where wake == nil { await Task.yield() }
        XCTAssertEqual(waits, [60, 120])
        push.forget(account: account)
        wake?.resume()
        for _ in 0 ..< 100 { await Task.yield() }
        XCTAssertEqual(asked, [key])
    }

    /// libtacky 1.5 answers the registration of a target removed meanwhile with an error.
    func testAnAccountTurnedOffWhileItRegistersWaitsForNothingWhenTurnedOn() async throws {
        let (api, transport) = try await makeAPI()
        let push = PublicPush(tags: AppPushTags()) { _ in }
        transport.onSend = { [weak transport] frame in
            guard let token = frame.token else { return }
            Task { @MainActor in
                push.forget(account: "ann@example.org")
                transport?.fail(token, "The target was removed before the push service answered")
            }
        }
        let registered = try await push.register(account, node: node, module: module, api: api, now: start)
        XCTAssertFalse(registered)
        XCTAssertTrue(push.isDue(account, node: node, module: module, now: start), "no refusal to wait out")
        XCTAssertEqual(push.tags, AppPushTags())
    }

    func testTheEnvelopeKeyGoesWithTheTargetAndANewOneIsDue() async throws {
        let (api, transport) = try await makeAPI()
        transport.answerRequests { _ in "" }
        var saved = AppPushTags()
        let push = PublicPush(tags: AppPushTags()) { saved = $0 }
        _ = try await push.register(account, node: node, module: module, api: api, now: start)
        XCTAssertEqual(transport.last("push", "set_public_target")?.args["options"], .null, "without a key the bare target")
        // a registration from before there was a key is made again with it
        XCTAssertTrue(push.isDue(account, node: node, module: module, envelopeKey: "S2V5", now: start))
        let registered = try await push.register(account, node: node, module: module, envelopeKey: "S2V5", api: api, now: start)
        XCTAssertTrue(registered)
        XCTAssertEqual(
            transport.last("push", "set_public_target")?.args["options"],
            ["apushEncryptionPublicKey": "S2V5", "apushRead": "1", "apushCalls": "also"],
            "no pushModule, which libtacky refuses there; a mod_apush with the key pushes no call to one that takes none"
        )
        XCTAssertEqual(saved.accounts[key]?.envelopeKey, "S2V5")
        XCTAssertFalse(push.isDue(account, node: node, module: module, envelopeKey: "S2V5", now: start))
        XCTAssertTrue(push.isDue(account, node: node, module: module, envelopeKey: "TmV3", now: start))
    }

    func testTagsWrittenBeforeThereWasAKeyAreRead() throws {
        let old = Data(#"{"accounts":{"ann@example.org":{"tag":"t1","node":"a1b2","module":"anotherimIOSprod","registeredAt":0}},"own":[]}"#.utf8)
        let tags = try JSONDecoder().decode(AppPushTags.self, from: old)
        XCTAssertEqual(tags.accounts[key]?.tag, "t1")
        XCTAssertNil(tags.accounts[key]?.envelopeKey)
    }

    func testATargetDeclaredOverTheServersOwnIsNotRemovedButDeclaredAgain() async throws {
        let (api, transport) = try await makeAPI()
        let push = PublicPush(tags: AppPushTags()) { _ in }
        var asked: [String] = []
        push.retry = { asked.append($0) }
        push.note(services: [], account: account)
        transport.onSend = { [weak transport] frame in
            guard let token = frame.token else { return }
            guard frame.method != "info" else {
                transport?.answer(token, discoInfo(["https://ns.another.im/push/apush/0"]))
                return
            }
            Task { @MainActor in
                // a later sweep finds push.another.im among the server's services
                push.note(services: ["push.another.im"], account: "ann@example.org")
                await push.askServer("ann@example.org", api: api)
                XCTAssertEqual(push.way(of: "ann@example.org"), .own)
                transport?.answer(token, "")
            }
        }
        let registered = try await push.register(account, node: node, module: module, api: api, now: start)
        XCTAssertFalse(registered)
        for _ in 0 ..< 100 { await Task.yield() }
        XCTAssertNil(transport.last("push", "remove_target"), "the same service and node are the own target's now")
        XCTAssertEqual(asked, [key])
    }

    func testALateAnswerForAReplacedTokenChangesNothing() async throws {
        let (api, transport) = try await makeAPI()
        let push = PublicPush(tags: AppPushTags()) { _ in }
        let (account, node, module, start) = (account, node, module, start)
        let old = Task { try await push.register(account, node: node, module: module, api: api, now: start) }
        await waitUntil { await MainActor.run { transport.calls("push", "set_public_target").count == 1 } }
        let new = Task { try await push.register(account, node: "c3d4", module: module, api: api, now: start) }
        await waitUntil { await MainActor.run { transport.calls("push", "set_public_target").count == 2 } }
        let held = transport.calls("push", "set_public_target").compactMap(\.token)
        XCTAssertEqual(held.count, 2)
        transport.answer(held[1], "")
        let newRegistered = try await new.value
        transport.answer(held[0], "")
        let oldRegistered = try await old.value
        XCTAssertTrue(newRegistered)
        XCTAssertFalse(oldRegistered)
        XCTAssertEqual(push.tags.accounts[key]?.node, "c3d4")
    }

    func testAnAccountForgottenWhileItRegistersIsWithdrawn() async throws {
        let (api, transport) = try await makeAPI()
        let push = PublicPush(tags: AppPushTags()) { _ in }
        transport.onSend = { [weak transport] frame in
            guard let token = frame.token else { return }
            Task { @MainActor in
                push.forget(account: "ann@example.org")
                transport?.answer(token, "")
            }
        }
        let registered = try await push.register(account, node: node, module: module, api: api, now: start)
        XCTAssertFalse(registered)
        XCTAssertEqual(push.tags, AppPushTags())
        // a notify sent after the answer
        for _ in 0 ..< 100 where transport.last("push", "remove_target") == nil { await Task.yield() }
        XCTAssertEqual(transport.last("push", "remove_target")?.args["node"], .string(node))
    }

    /// More than one server may hold the token and the envelope key, and one
    /// can register the token at the public path under a tag of its own.
    func testAnEnvelopeIsBelievedForItsTagsAccountAlone() {
        var tags = AppPushTags()
        let tag = tags.entry(account: account).tag
        XCTAssertEqual(AppPushEnvelope.sealed(in: ["apushEncrypted": "AQ=="], tags: tags), "AQ==")
        XCTAssertEqual(AppPushEnvelope.sealed(in: ["apushEncrypted": "AQ==", "apushTag": ""], tags: tags), "AQ==")
        XCTAssertEqual(AppPushEnvelope.sealed(in: ["apushEncrypted": "AQ==", "apushTag": tag], tags: tags), "AQ==")
        XCTAssertNil(AppPushEnvelope.sealed(in: ["apushEncrypted": "AQ==", "apushTag": "invented"], tags: tags))
        XCTAssertNil(AppPushEnvelope.sealed(in: ["apushEncrypted": "AQ==", "apushTag": 1], tags: tags))
        XCTAssertNil(AppPushEnvelope.sealed(in: ["apushTag": tag], tags: tags))

        XCTAssertEqual(AppPushEnvelope.account(of: ["apushTag": tag], tags: tags), key)
        XCTAssertNil(AppPushEnvelope.account(of: ["apushTag": "invented"], tags: tags))
        XCTAssertNil(AppPushEnvelope.account(of: [:], tags: tags))

        XCTAssertTrue(AppPushEnvelope.believes(account: "bob@another.im", tagged: nil))
        XCTAssertTrue(AppPushEnvelope.believes(account: account, tagged: key))
        XCTAssertFalse(AppPushEnvelope.believes(account: "bob@another.im", tagged: key))

        // a tag that names no account here is shown quiet, never as apushd's placeholder; a push with none as it came
        XCTAssertTrue(AppPushEnvelope.namesNobody(["apushTag": "invented"], tags: tags))
        XCTAssertTrue(AppPushEnvelope.namesNobody(["apushTag": 1], tags: tags))
        XCTAssertFalse(AppPushEnvelope.namesNobody(["apushTag": tag], tags: tags))
        XCTAssertFalse(AppPushEnvelope.namesNobody(["apushTag": ""], tags: tags))
        XCTAssertFalse(AppPushEnvelope.namesNobody(["apushEncrypted": "AQ=="], tags: tags))
    }

    /// a push without a summary: apushd's alert makes it a message, none a wake-up, and only where its tag is ours
    func testAPushWithNoEnvelopeIsAMessageOrAWakeUpByItsAlert() {
        var tags = AppPushTags()
        let tag = tags.entry(account: "Me@Example.org").tag
        let alert: [AnyHashable: Any] = ["alert": ["title": "New Message", "body": "New Message?"], "content-available": 1]
        let silent: [AnyHashable: Any] = ["content-available": 1]
        XCTAssertEqual(AppPushEnvelope.unsealed(["aps": alert, "apushTag": tag], tags: tags, opened: false), .message(account: "me@example.org"))
        XCTAssertEqual(AppPushEnvelope.unsealed(["aps": silent, "apushTag": tag], tags: tags, opened: false), .wake(account: "me@example.org"))
        XCTAssertNil(AppPushEnvelope.unsealed(["aps": silent], tags: tags, opened: false), "our own server's keepalive has nothing to fetch")
        XCTAssertNil(AppPushEnvelope.unsealed(["aps": silent, "apushTag": "invented"], tags: tags, opened: false))
        XCTAssertNil(
            AppPushEnvelope.unsealed(["aps": silent, "apushTag": tag, "apushEncrypted": "AQ=="], tags: tags, opened: false),
            "a read or call-end push that did not open is no wake-up"
        )
        XCTAssertEqual(
            AppPushEnvelope.unsealed(["aps": alert, "apushTag": tag, "apushEncrypted": "AQ=="], tags: tags, opened: false),
            .message(account: "me@example.org"),
            "an alert whose envelope did not open is still a message"
        )
        XCTAssertNil(AppPushEnvelope.unsealed(["aps": silent, "apushTag": tag, "apushEncrypted": "AQ=="], tags: tags, opened: true))
    }

    func testASenderlessNoticeHasAThreadOfItsAccount() {
        XCTAssertEqual(AppPushThread.senderless(account: account), "ann@example.org|")
        XCTAssertTrue(AppPushThread.isSenderless("ann@example.org|"))
        XCTAssertFalse(AppPushThread.isSenderless("ann@example.org|bob@example.org"))
        XCTAssertFalse(AppPushThread.isSenderless(""))
    }
}
