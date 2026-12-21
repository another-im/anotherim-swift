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
        let request = ReportRequest.message(row(1, serverID: "s1"), chat: reed, chatName: "Reed", account: ann, isRoom: false, author: .gone)
        XCTAssertEqual(request, .report(ReportTarget(account: ann, jid: reed, name: "Reed", messageIDs: ["s1"])))

        let unarchived = ReportRequest.message(row(2), chat: reed, chatName: "Reed", account: ann, isRoom: false, author: .gone)
        XCTAssertEqual(unarchived, .report(ReportTarget(account: ann, jid: reed, name: "Reed", messageIDs: [])))

        XCTAssertNil(ReportRequest.message(row(3, outgoing: true), chat: reed, chatName: "Reed", account: ann, isRoom: false, author: .gone))

        // A row they took back or a call's: the person is reported, the id is not sent (`recentIDs` leaves them out too).
        let retracted = ReportRequest.message(row(4, serverID: "s4", extra: ["retracted": .bool(true)]), chat: reed, chatName: "Reed", account: ann, isRoom: false, author: .gone)
        XCTAssertEqual(retracted, .report(ReportTarget(account: ann, jid: reed, name: "Reed", messageIDs: [])))
        let call = ReportRequest.message(row(5, serverID: "s5", extra: ["content": ["type": "call"]]), chat: reed, chatName: "Reed", account: ann, isRoom: false, author: .gone)
        XCTAssertEqual(call, .report(ReportTarget(account: ann, jid: reed, name: "Reed", messageIDs: [])))
    }

    func testADomainIsNeverReported() throws {
        // A server's notices, a gateway: XEP-0191 blocks a domain with everyone on it.
        let ann = try ann
        let domain = try BareJID("example.net")
        XCTAssertFalse(ReportTarget.isReportable(domain, account: ann))
        XCTAssertFalse(ReportTarget.isReportable(ann, account: ann))
        XCTAssertTrue(ReportTarget.isReportable(try reed, account: ann))
        XCTAssertNil(ReportTarget.person(domain, name: "example.net", account: ann, messages: [row(1, serverID: "s1")]))
        XCTAssertNil(ReportRequest.message(row(1, serverID: "s1"), chat: domain, chatName: "example.net", account: ann, isRoom: false, author: .gone))
        XCTAssertFalse(ReportRequest.offers(row(1), chat: domain, account: ann, isRoom: false))
    }

    func testARoomMessageReportsTheOccupantsRealJIDOrSaysItIsHidden() throws {
        let ann = try ann
        let room = try BareJID("room@muc.example.org")
        let carol = try BareJID("carol@example.net")
        let message = row(1, serverID: "room-archive-id", extra: ["from_jid": "room@muc.example.org/carol", "chat_jid": "room@muc.example.org?join"])
        XCTAssertEqual(message.nick, "carol")

        let known = ReportRequest.message(message, chat: room, chatName: "Room", account: ann, isRoom: true, author: .present(carol))
        XCTAssertEqual(known, .report(ReportTarget(account: ann, jid: carol, name: "carol", messageIDs: [])), "the room's ids are not the server's")

        let hidden = ReportRequest.message(message, chat: room, chatName: "Room", account: ann, isRoom: true, author: .present(nil))
        XCTAssertEqual(hidden, .hiddenAddress(name: "carol"))

        let gone = ReportRequest.message(message, chat: room, chatName: "Room", account: ann, isRoom: true, author: .gone)
        XCTAssertEqual(gone, .gone(name: "carol"))
    }

    func testARoomMessagesAuthorIsTheOccupantUnderItsIdNotWhoeverHoldsTheNickNow() throws {
        // carol wrote under the nick "x" and left; bob holds "x" now. Her
        // occupant id (XEP-0421) names her, not him; a message with no id
        // is found by its nick, as before.
        let carol = try BareJID("carol@example.net")
        let bob = try BareJID("bob@example.net")
        let occupants: [String: TackyTypes.Occupant] = [
            "x": TackyTypes.Occupant(fromWire: .object(["nick": .string("x"), "occupant_id": .string("B"), "jid": .string("bob@example.net/laptop")])),
            "y": TackyTypes.Occupant(fromWire: .object(["nick": .string("y"), "occupant_id": .string("C")]))
        ]
        let byNick: (String) -> BareJID? = { $0 == "x" ? bob : nil }
        let from: [String: JSONValue] = ["from_jid": "room@muc.example.org/x", "chat_jid": "room@muc.example.org?join"]

        let carols = row(1, extra: from.merging(["occupant_id": .string("A")]) { _, new in new })
        XCTAssertEqual(ReportRequest.author(of: carols, occupants: occupants, byNick: byNick), .gone, "not bob, who holds her nick")

        let bobs = row(2, extra: from.merging(["occupant_id": .string("B")]) { _, new in new })
        XCTAssertEqual(ReportRequest.author(of: bobs, occupants: occupants, byNick: byNick), .present(bob), "the bare JID of his full one")

        let hidden = row(3, extra: from.merging(["occupant_id": .string("C")]) { _, new in new })
        XCTAssertEqual(ReportRequest.author(of: hidden, occupants: occupants, byNick: byNick), .present(nil), "here, the address hidden")

        let noID = row(4, extra: from)
        XCTAssertEqual(ReportRequest.author(of: noID, occupants: occupants, byNick: byNick), .present(bob), "a room without ids: by the nick")
        XCTAssertEqual(ReportRequest.author(of: noID, occupants: occupants) { _ in carol }, .present(carol))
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

    func testWhereReportIsOffered() throws {
        let ann = try ann
        let reed = try reed
        let theirs = row(1)
        let ours = row(2, outgoing: true)
        XCTAssertTrue(ReportRequest.offers(theirs, chat: reed, account: ann, isRoom: false))
        XCTAssertFalse(ReportRequest.offers(ours, chat: reed, account: ann, isRoom: false))
        XCTAssertFalse(ReportRequest.offers(theirs, chat: ann, account: ann, isRoom: false), "the self chat")
        XCTAssertFalse(ReportRequest.offers(theirs, chat: reed, account: ann, isRoom: true), "a room row with no nick names no one")
    }

    func testTheSheetSaysANameOnOneLineInsideABidiIsolate() {
        // A nick with a right-to-left override or a line break cannot turn the sentence around it.
        XCTAssertEqual(ReportTarget.shownName("Reed"), "\u{2068}Reed\u{2069}")
        XCTAssertEqual(ReportTarget.shownName("a\u{202E}b\nc\u{200F}d"), "\u{2068}abcd\u{2069}")
        XCTAssertEqual(ReportTarget.shownName("Ann 🙂 أحمد"), "\u{2068}Ann 🙂 أحمد\u{2069}", "letters and emoji of every script stay")
    }

    // MARK: - The sheet's model

    private func makeModel(ids: [String] = [], blocks: Bool = true, reads: Bool = true, report: @escaping @Sendable (FakeTransport, JSONValue) -> Void) async throws -> (ReportModel, FakeTransport) {
        let transport = FakeTransport()
        transport.answerRequests { frame in
            switch "\(frame.module) \(frame.method)" {
            case "blocking supported": return .bool(blocks)
            case "caps server_features": return reads ? ["urn:xmpp:blocking", "urn:xmpp:reporting:1"] : ["urn:xmpp:blocking"]
            default: return .null
            }
        }
        let answer = transport.onSend
        transport.onSend = { [weak transport] frame in
            if frame.module == "blocking", frame.method == "report", let transport, let token = frame.token {
                report(transport, token)
            } else {
                answer?(frame)
            }
        }
        let runtime = try AppEnvironment.makeForTesting(transport: transport).xmppRuntime()
        try await runtime.start()
        let model = ReportModel(target: ReportTarget(account: try ann, jid: try reed, name: "Reed", messageIDs: ids), runtime: runtime)
        let watching = Task { await model.watch() }
        addTeardownBlock { watching.cancel() }
        transport.emit("conn", "State", ["acc": "ann@example.org", "state": "connected"])
        await waitUntil { await MainActor.run { model.isOnline && model.serverBlocks == blocks && model.serverReadsReports == (blocks && reads) } }
        return (model, transport)
    }

    func testTheModelSendsTheChosenReasonTheTrimmedCommentAndTheIds() async throws {
        let (model, transport) = try await makeModel(ids: ["s1"]) { $0.answer($1, "reported") }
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
        let (model, _) = try await makeModel { $0.fail($1, "service-unavailable") }
        let outcome = await model.send()
        XCTAssertNil(outcome)
        XCTAssertEqual(model.error, "service-unavailable")
        XCTAssertFalse(ReportModel(target: model.target, runtime: nil).canSend, "no backend, no report")
    }

    func testTheSheetPromisesTheReportOnlyWhereTheServerReadsIt() async throws {
        let (blocksAlone, _) = try await makeModel(reads: false) { $0.answer($1, "blocked") }
        XCTAssertFalse(blocksAlone.serverReadsReports)
        XCTAssertTrue(blocksAlone.canSend, "offered all the same: they are blocked")
        let outcome = await blocksAlone.send()
        XCTAssertEqual(outcome, .blockedOnly)

        let (neither, _) = try await makeModel(blocks: false) { $0.answer($1, "blocked") }
        XCTAssertFalse(neither.canSend, "a report stands on the block")
    }

    func testTheTickIsOfferedOnlyWhereTheServerReadsReportsOfAPerson() async throws {
        for reads in [true, false] {
            let transport = FakeTransport()
            transport.answerRequests { frame in
                switch "\(frame.module) \(frame.method)" {
                case "blocking supported": return true
                case "caps server_features": return reads ? ["urn:xmpp:reporting:1"] : []
                default: return .null
                }
            }
            let env = AppEnvironment.makeForTesting(transport: transport)
            try await env.xmppRuntime().start()
            let target = await env.reportTarget(try reed, name: "Reed", account: try ann, messages: [row(1, serverID: "s1")])
            XCTAssertEqual(target?.messageIDs, reads ? ["s1"] : nil)
            let domain = await env.reportTarget(try BareJID("example.net"), name: "example.net", account: try ann)
            XCTAssertNil(domain)
        }
    }
}
