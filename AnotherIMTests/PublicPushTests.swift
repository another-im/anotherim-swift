import Foundation
import XCTest
@testable import AnotherIM

/// Push over push.another.im's public path: which accounts take it, when the
/// register command runs, and whose a tagged push is.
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

    func testAnOwnServerStandsThroughASweepThatMissesIt() {
        let push = PublicPush(tags: AppPushTags()) { _ in }
        push.note(services: ["Push.Another.im"], account: account)
        XCTAssertEqual(push.way(of: account), .own)
        push.note(services: [], account: account)
        XCTAssertEqual(push.way(of: account), .own)
        push.forget(account: account)
        XCTAssertEqual(push.way(of: account), .undecided)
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
    }

    func testASenderlessNoticeHasAThreadOfItsAccount() {
        XCTAssertEqual(AppPushThread.senderless(account: account), "ann@example.org|")
        XCTAssertTrue(AppPushThread.isSenderless("ann@example.org|"))
        XCTAssertFalse(AppPushThread.isSenderless("ann@example.org|bob@example.org"))
        XCTAssertFalse(AppPushThread.isSenderless(""))
    }
}
