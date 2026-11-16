import Foundation
import XCTest
@testable import AnotherIM

/// Report… (ReportSheet.swift): the `blocking report` frame, who is reported
/// from where and with which message ids, and the sheet's model.
@MainActor
final class ReportTests: XCTestCase {
    private var ann: BareJID {
        get throws { try BareJID("ann@example.org") }
    }

    private var reed: BareJID {
        get throws { try BareJID("reed@example.org") }
    }

    private func makeAPI() async throws -> (TackyAPI, FakeTransport) {
        let (backend, transport) = try await makeBackend()
        return (TackyAPI(backend: backend), transport)
    }

    private func row(_ timestamp: Int, outgoing: Bool = false, serverID: String = "", extra: [String: JSONValue] = [:]) -> TackyMessage {
        var args: [String: JSONValue] = ["timestamp": .number(Double(timestamp)), "is_outgoing": .bool(outgoing)]
        if !serverID.isEmpty { args["server_id"] = .string(serverID) }
        return TackyMessage(.object(args.merging(extra) { _, new in new }))
    }

    private func member(nick: String, jid: String, isSelf: Bool = false) -> RoomPresentation.MemberRow {
        RoomPresentation.MemberRow(
            nick: nick, jid: jid, rank: RoomRank(affiliation: "none", role: "participant"),
            affiliation: "none", role: "participant", show: "", status: "",
            isSelf: isSelf, occupant: nil, member: nil
        )
    }

    // MARK: - The frame

    func testReportSendsTheReasonAndLeavesNoIdsAndNoTextOut() async throws {
        let (api, transport) = try await makeAPI()
        transport.answerRequests { _ in "reported" }

        let outcome = try await api.report("ann@example.org", jid: "spam@example.net", reason: .spam)
        XCTAssertEqual(outcome, .reported)
        let frame = try XCTUnwrap(transport.last("blocking", "report"))
        XCTAssertNotNil(frame.token, "a request: a refused block reaches the sheet")
        XCTAssertEqual(frame.args, ["acc": "ann@example.org", "jid": "spam@example.net", "reason": "spam"])
    }

    func testReportCarriesTheIdsAndTheWords() async throws {
        let (api, transport) = try await makeAPI()
        transport.answerRequests { _ in "blocked" }

        let outcome = try await api.report("ann@example.org", jid: "troll@example.net", reason: .abuse, ids: ["s1", "s2"], text: "threats")
        XCTAssertEqual(outcome, .blockedOnly, "a server that does not read reports blocks alone")
        XCTAssertEqual(
            transport.last("blocking", "report")?.args,
            ["acc": "ann@example.org", "jid": "troll@example.net", "reason": "abuse", "ids": ["s1", "s2"], "text": "threats"]
        )

        _ = try await api.report("ann@example.org", jid: "troll@example.net", reason: .abuse, text: "")
        XCTAssertTrue(transport.last("blocking", "report")?.args["text"].isNull ?? false, "empty words are no key")
    }

    func testAReportTheServerRefusesThrows() async throws {
        let (api, transport) = try await makeAPI()
        transport.onSend = { [weak transport] frame in
            guard let token = frame.token else { return }
            transport?.fail(token, "not-allowed")
        }
        do {
            _ = try await api.report("ann@example.org", jid: "spam@example.net", reason: .spam)
            XCTFail("the refusal should have thrown")
        } catch {
            XCTAssertEqual(error as? TackyError, .backend("not-allowed"))
        }
    }

    // MARK: - Whom, and which messages

    func testAPersonGoesWithTheirLatestOwnMessagesOnly() throws {
        let ann = try ann
        let reed = try reed
        var messages = (1 ... 12).map { row($0, serverID: "s\($0)") }
        messages.append(row(13, outgoing: true, serverID: "ours"))
        messages.append(row(14, serverID: "gone", extra: ["retracted": true]))
        messages.append(row(15, serverID: "call", extra: ["content": ["type": "call"]]))
        messages.append(row(16, serverID: "notice", extra: ["content": ["type": "omemo_session"]]))
        messages.append(row(17))

        let target = ReportTarget.person(reed, name: "Reed", account: ann, messages: messages)
        XCTAssertEqual(target?.messageIDs, (3 ... 12).map { "s\($0)" }, "the ten latest of theirs, oldest first")
        XCTAssertEqual(target?.jid, reed)
        XCTAssertEqual(ReportTarget.person(reed, name: "Reed", account: ann)?.messageIDs, [], "from their page, none")
        XCTAssertNil(ReportTarget.person(ann, name: "Me", account: ann), "never ourselves")
    }

    func testAMessageInAChatReportsThePeerWithThatMessage() throws {
        let ann = try ann
        let reed = try reed
        let request = ReportRequest.message(row(1, serverID: "s1"), chat: reed, chatName: "Reed", account: ann, isRoom: false, realJID: nil)
        XCTAssertEqual(request, .report(ReportTarget(account: ann, jid: reed, name: "Reed", messageIDs: ["s1"])))

        let unarchived = ReportRequest.message(row(2), chat: reed, chatName: "Reed", account: ann, isRoom: false, realJID: nil)
        XCTAssertEqual(unarchived, .report(ReportTarget(account: ann, jid: reed, name: "Reed", messageIDs: [])))

        XCTAssertNil(ReportRequest.message(row(3, outgoing: true), chat: reed, chatName: "Reed", account: ann, isRoom: false, realJID: nil))
    }

    func testARoomMessageReportsTheOccupantsRealJIDOrSaysItIsHidden() throws {
        let ann = try ann
        let room = try BareJID("room@muc.example.org")
        let carol = try BareJID("carol@example.net")
        let message = row(1, serverID: "room-archive-id", extra: ["from_jid": "room@muc.example.org/carol", "chat_jid": "room@muc.example.org?join"])
        XCTAssertEqual(message.nick, "carol")

        let known = ReportRequest.message(message, chat: room, chatName: "Room", account: ann, isRoom: true, realJID: carol)
        XCTAssertEqual(known, .report(ReportTarget(account: ann, jid: carol, name: "carol", messageIDs: [])), "the room's ids are not the server's")

        let hidden = ReportRequest.message(message, chat: room, chatName: "Room", account: ann, isRoom: true, realJID: nil)
        XCTAssertEqual(hidden, .hiddenAddress(name: "carol"))
    }

    func testAMemberCardReportsTheRealJID() throws {
        let ann = try ann
        XCTAssertEqual(
            ReportRequest.member(member(nick: "carol", jid: "carol@example.net"), account: ann),
            .report(ReportTarget(account: ann, jid: try BareJID("carol@example.net"), name: "carol", messageIDs: []))
        )
        XCTAssertEqual(ReportRequest.member(member(nick: "carol", jid: ""), account: ann), .hiddenAddress(name: "carol"))
        XCTAssertNil(ReportRequest.member(member(nick: "ann", jid: "ann@example.org", isSelf: true), account: ann))
    }

    func testWhereReportIsOffered() {
        let theirs = row(1)
        let ours = row(2, outgoing: true)
        XCTAssertTrue(ReportRequest.offers(theirs, isRoom: false, isSelfChat: false))
        XCTAssertFalse(ReportRequest.offers(ours, isRoom: false, isSelfChat: false))
        XCTAssertFalse(ReportRequest.offers(theirs, isRoom: false, isSelfChat: true))
        XCTAssertFalse(ReportRequest.offers(theirs, isRoom: true, isSelfChat: false), "a room row with no nick names no one")

        XCTAssertTrue(ReportRequest.offersAtGate(.ask, messages: [ours, theirs]))
        XCTAssertFalse(ReportRequest.offersAtGate(.ask, messages: [ours]), "a stranger who has not written")
        XCTAssertFalse(ReportRequest.offersAtGate(.waiting, messages: [theirs]))
        XCTAssertFalse(ReportRequest.offersAtGate(.open, messages: [theirs]))
    }

    // MARK: - The sheet's model

    func testTheModelSendsTheChosenReasonTheTrimmedCommentAndTheIds() async throws {
        let (api, transport) = try await makeAPI()
        transport.answerRequests { _ in "reported" }
        let model = ReportModel(target: ReportTarget(account: try ann, jid: try reed, name: "Reed", messageIDs: ["s1"]), api: api)
        XCTAssertEqual(model.reason, .spam, "spam first, as the web's box")

        model.reason = .abuse
        model.comment = "  \n"
        XCTAssertNil(model.text)
        model.comment = "  insults  "
        let outcome = await model.send()

        XCTAssertEqual(outcome, .reported)
        XCTAssertFalse(model.busy)
        XCTAssertEqual(
            transport.last("blocking", "report")?.args,
            ["acc": "ann@example.org", "jid": "reed@example.org", "reason": "abuse", "ids": ["s1"], "text": "insults"]
        )
    }

    func testTheModelSaysARefusal() async throws {
        let (api, transport) = try await makeAPI()
        transport.onSend = { [weak transport] frame in
            guard let token = frame.token else { return }
            transport?.fail(token, "service-unavailable")
        }
        let model = ReportModel(target: ReportTarget(account: try ann, jid: try reed, name: "Reed", messageIDs: []), api: api)
        let outcome = await model.send()
        XCTAssertNil(outcome)
        XCTAssertEqual(model.error, "service-unavailable")

        XCTAssertFalse(ReportModel(target: model.target, api: nil).canSend, "no backend, no report")
    }
}
