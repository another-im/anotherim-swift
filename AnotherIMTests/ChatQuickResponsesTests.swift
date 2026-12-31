import SwiftUI
import XCTest
@testable import AnotherIM

/// XEP-0439: which rows draw buttons, which replies are live, what a press sends and what a refusal says.
@MainActor
final class ChatQuickResponsesTests: XCTestCase {
    private let room = "sovkhoz@conference.example.org?join"

    private func row(_ stamp: Double, _ fields: [String: JSONValue] = [:]) -> JSONValue {
        var row: [String: JSONValue] = [
            "timestamp": .number(stamp), "id": .string("r\(Int(stamp))"), "jid": "bot@example.org", "from_jid": "bot@example.org",
            "is_outgoing": false, "server_status": "sent", "content": ["type": "text", "body": "Норма выдана"]
        ]
        row.merge(fields) { $1 }
        return .object(row)
    }

    private let buttons: JSONValue = [["id": "55:yes", "label": "Принять"], ["id": "55:no", "label": "Отказаться"]]
    private let replies: JSONValue = [["value": "Хорошо", "label": "Хорошо"], ["value": "Прошу добавки", "label": "👍"]]

    private func live(_ rows: [JSONValue], isRoom: Bool = false, atTail: Bool = true) -> String? {
        ChatQuickResponses.responding(ChatScreenLayout.buildItems(rows.map(TackyMessage.init)), isRoom: isRoom, atTail: atTail)?.rowID
    }

    private func marks(_ rows: [JSONValue], isRoom: Bool = false, presses: ChatQuickPresses = ChatQuickPresses()) -> [Int64: ChatQuickMark] {
        ChatQuickResponses.marks(ChatScreenLayout.buildItems(rows.map(TackyMessage.init)), isRoom: isRoom, atTail: true, presses: presses)
    }

    // MARK: - What is drawn

    func testAReceivedMessageDrawsItsButtonsAndARoomsNeverItsReplies() {
        func drawn(_ fields: [String: JSONValue], isRoom: Bool = false) -> [Int] {
            let message = TackyMessage(row(1, ["actions": buttons, "responses": replies].merging(fields) { $1 }))
            return [ChatQuickResponses.actions(of: message, isRoom: isRoom).count, ChatQuickResponses.responses(of: message, isRoom: isRoom).count]
        }
        XCTAssertEqual(drawn([:]), [2, 2])
        XCTAssertEqual(drawn(["encryption": "omemo"]), [2, 2], "pressed with an ordinary message")
        XCTAssertEqual(drawn(["is_outgoing": true]), [0, 0], "ours are not ours to press")
        XCTAssertEqual(drawn(["retracted": true]), [0, 0])
        XCTAssertEqual(drawn([:], isRoom: true), [2, 0])
        XCTAssertEqual(drawn(["encryption": "omemo"], isRoom: true), [0, 0], "its press would go to every member")
        XCTAssertFalse(ChatQuickResponses.offers(TackyMessage(row(1)), isRoom: false))
    }

    func testTheRepliesOfTheNewestReceivedMessageAreLive() {
        let older = row(1, ["responses": replies]), newest = row(2, ["responses": replies])
        XCTAssertEqual(live([older, newest]), "r2")
        XCTAssertNil(live([newest, row(3, ["is_outgoing": true])]), "we wrote after it")
        XCTAssertNil(live([newest, row(3)]), "a later message without a keyboard takes it away")
        XCTAssertNil(live([newest, row(3, ["actions": buttons, "content": ["type": "text", "body": ""]])]))
        XCTAssertEqual(live([newest, row(3, ["content": ["type": "text", "body": ""]])]), "r2", "nothing in it")
        XCTAssertEqual(live([newest, row(3, ["is_outgoing": true, "retracted": true])]), "r2")
        XCTAssertNil(live([newest], isRoom: true))
        XCTAssertNil(live([newest], atTail: false), "the newest rows are not here")
        XCTAssertNil(live([]))
        XCTAssertEqual(marks([older, newest]), [2: ChatQuickMark(isLive: true)])
        XCTAssertEqual(marks([older, newest], presses: ChatQuickPresses(answered: ["r2"])), [:], "chosen, its message not here yet")
        XCTAssertEqual(marks([row(1), row(2)]), [:], "a chat without buttons costs its rows nothing")
    }

    func testAnEncryptedRowShowsWhatWasPressedWhileItOffersIt() {
        let asked = row(1, ["actions": buttons, "encryption": "omemo"])
        let answer = row(2, ["is_outgoing": true, "reply_to_ts": 1, "content": ["type": "text", "body": "Принять"]])
        XCTAssertEqual(marks([asked, answer])[1]?.chosen, "55:yes")
        XCTAssertEqual(marks([asked], presses: ChatQuickPresses(sent: ["r1": "55:no"]))[1]?.chosen, "55:no")
        XCTAssertNil(marks([asked, row(2, ["is_outgoing": true, "reply_to_ts": 1])])[1], "other words are no press")
        let again = row(1, ["actions": [["id": "q2", "label": "Ещё"]], "encryption": "omemo"])
        XCTAssertNil(marks([again, answer], presses: ChatQuickPresses(sent: ["r1": "55:yes"]))[1], "corrected with other buttons")
        XCTAssertNil(marks([row(1, ["actions": buttons]), answer])[1], "a plain row's stay: Next is pressed again")
    }

    func testACorrectionOfTheButtonsAloneIsAChangeOfTheRow() {
        let before = TackyMessage(row(1, ["actions": buttons]))
        XCTAssertNotEqual(before, TackyMessage(row(1, ["actions": [["id": "q2", "label": "Ещё"]]])))
        XCTAssertNotEqual(before, TackyMessage(row(1)))
        XCTAssertNotEqual(TackyMessage(row(1, ["responses": replies])), TackyMessage(row(1)))
        XCTAssertFalse(ChatScreenLayout.drawsAlone(before, TackyMessage(row(1)), isGroupChat: false), "the next bubble's corner joins it now")
    }

    func testABubbleWithButtonsIsNotJoinedToTheNextOne() {
        let rows = [row(1), row(2, ["actions": buttons]), row(3)].map(TackyMessage.init)
        let joins = ChatScreenLayout.buildItems(rows).compactMap { item -> ChatBubbleJoin.Value? in
            if case .message(let container) = item { container.joins } else { nil }
        }
        XCTAssertEqual(joins, [.init(above: false, below: true), .init(above: true, below: false), .init(above: false, below: false)])
    }

    // MARK: - Words

    func testAReplyThatSendsOtherWordsShowsThem() {
        func shown(_ value: String, _ label: String) -> String {
            ChatQuickResponses.shownValue(TackyTypes.QuickResponse(label: label, value: value))
        }
        XCTAssertEqual(shown("Small", "Small"), "")
        XCTAssertEqual(shown("yes ", "Yes"), "")
        XCTAssertEqual(shown("Large", "Large one"), "Large")
        XCTAssertEqual(shown("I agree to transfer 500 EUR", "👍"), "I agree to transfer 500 EUR")
    }

    func testARefusalIsSaidInWords() {
        XCTAssertEqual(ChatQuickResponses.refusal(condition: "item-not-found", text: ""), "Refused: Not found")
        XCTAssertEqual(ChatQuickResponses.refusal(condition: "item-not-found", text: "The file\nis \u{202E}gone"), "Refused: The file is gone")
        XCTAssertEqual(ChatQuickResponses.refusal(condition: "delivery", text: ""), "Refused")
        XCTAssertEqual(ChatQuickResponses.refusal(condition: "conflict", text: String(repeating: "н", count: 300)).count, "Refused: ".count + 200)
    }

    // MARK: - Presses

    private func open(_ rows: [JSONValue], fails: Bool = false) async throws -> (ChatViewModel, FakeTransport) {
        let transport = FakeTransport()
        let env = AppEnvironment.makeForTesting(transport: transport)
        try await env.xmppRuntime().start()
        transport.answerRequests { frame in
            switch (frame.module, frame.method) {
            case ("message", "history"): .array(rows)
            case ("message", "send"), ("message", "select_action"): fails ? nil : 1
            case ("blocking", _): .array([])
            default: .null
            }
        }
        let entry = ChatEntry(["jid": "bot@example.org", "kind": "chat", "name": "Bot"])
        let model = ChatViewModel(appEnv: env, owner: try BareJID("me@example.org"), peer: try BareJID("bot@example.org"), entry: entry)
        await model.start()
        await waitUntil { await MainActor.run { model.messages.count == rows.count && model.canSend } }
        return (model, transport)
    }

    private func mark(_ model: ChatViewModel, _ stamp: Int64) -> ChatQuickMark? {
        model.markedItems.lazy.compactMap { item -> ChatMessageContainerItem? in
            if case .message(let container) = item { container } else { nil }
        }.first { $0.message.timestamp == stamp }?.config.quick
    }

    func testAPlainRowsPressIsToldToItsSenderAndWaitsForTheAnswer() async throws {
        let (model, transport) = try await open([row(1), row(2, ["actions": buttons])])
        defer { model.stop() }
        let before = model.markedItems
        XCTAssertFalse(model.press(model.messages[1].actions[0], on: model.messages[1]), "no message goes")
        await waitUntil { transport.last("message", "select_action") != nil }
        XCTAssertEqual(
            transport.last("message", "select_action")?.args,
            ["acc": "me@example.org", "chat": "bot@example.org", "message_id": "r2", "id": "55:yes"]
        )
        XCTAssertNil(transport.last("message", "send"))
        XCTAssertEqual(mark(model, 2), ChatQuickMark(waiting: "55:yes"))
        XCTAssertEqual(zip(before, model.markedItems).filter { $0 != $1 }.map(\.1.rowTimestamp), [2], "no other row is drawn again")

        transport.emit("message", "Edited", ["acc": "me@example.org", "jid": "bot@example.org", "message": row(2, ["actions": [["id": "q2", "label": "Ещё"]]])])
        await waitUntil { await MainActor.run { model.messages[1].actions.map(\.id) == ["q2"] } }
        XCTAssertEqual(model.messages[1].actions.map(\.id), ["q2"], "a correction brings its own buttons")
        XCTAssertEqual(mark(model, 2), ChatQuickMark(), "and answers the press")
    }

    func testARefusedPressIsSaid() async throws {
        let (model, transport) = try await open([row(2, ["actions": buttons])])
        defer { model.stop() }
        _ = model.press(model.messages[0].actions[0], on: model.messages[0])
        transport.emit("message", "ActionRefused", [
            "acc": "me@example.org", "chat": "bot@example.org", "message_id": "r2", "id": "55:yes", "condition": "service-unavailable", "text": ""
        ])
        await waitUntil { await MainActor.run { model.lastError != nil } }
        XCTAssertEqual(model.lastError, "Refused: Not available")
        XCTAssertEqual(mark(model, 2), ChatQuickMark())
    }

    func testAnEncryptedRowsPressGoesAsAReplyWithTheLabelOnce() async throws {
        let (model, transport) = try await open([row(2, ["actions": buttons, "encryption": "omemo"])])
        defer { model.stop() }
        model.setDraftText("недописанное")
        XCTAssertTrue(model.press(model.messages[0].actions[1], on: model.messages[0]))
        XCTAssertFalse(model.press(model.messages[0].actions[1], on: model.messages[0]), "a double tap")
        await waitUntil { transport.last("message", "send") != nil }
        await settle()
        XCTAssertEqual(transport.calls("message", "send").count, 1)
        let args = try XCTUnwrap(transport.last("message", "send")?.args)
        XCTAssertEqual(args["body"], "Отказаться")
        XCTAssertEqual(args["reply_to_id"], "r2")
        XCTAssertNil(transport.last("message", "select_action"), "its id never goes in the clear")
        XCTAssertEqual(mark(model, 2)?.chosen, "55:no")
        XCTAssertEqual(model.draftText, "недописанное", "the composer keeps its words")
    }

    func testAReplyChosenSendsItsValueOnceAndIsNoLongerLive() async throws {
        let (model, transport) = try await open([row(2, ["responses": replies])])
        defer { model.stop() }
        XCTAssertEqual(mark(model, 2)?.isLive, true)
        XCTAssertTrue(model.choose(model.messages[0].responses[1], on: model.messages[0]))
        XCTAssertFalse(model.choose(model.messages[0].responses[0], on: model.messages[0]))
        XCTAssertEqual(mark(model, 2)?.isLive, false)
        await waitUntil { transport.last("message", "send") != nil }
        XCTAssertEqual(transport.last("message", "send")?.args["body"], "Прошу добавки")
        XCTAssertEqual(transport.last("message", "send")?.args["reply_to_id"], .null)
    }

    // MARK: - The strip

    private func height(_ fields: [String: JSONValue], mark: ChatQuickMark = ChatQuickMark()) throws -> CGFloat {
        let env = AppEnvironment.makeForTesting(transport: FakeTransport())
        let item = try XCTUnwrap(ChatScreenLayout.buildItems([TackyMessage(row(1, fields))]).compactMap { item -> ChatMessageContainerItem? in
            if case .message(let container) = item { container } else { nil }
        }.first)
        var config = item.config
        config.quick = mark
        let view = ChatMessageRow(
            avatars: env.avatars, owner: try BareJID("me@example.org"), chat: try BareJID("bot@example.org"),
            container: ChatMessageContainerItem(message: item.message, config: config),
            canRetry: false, canReply: true, canReact: true, canEdit: false, canRetract: false, canForward: false,
            allowsPlaintextFallback: false, replyAuthor: "", onRetry: {}, onReply: {}, onOpenReply: {}, onReact: { _ in },
            onEdit: {}, onForward: {}, onDelete: {}, onPlaintextFallback: {}, onCopy: {}
        )
        return UIHostingController(rootView: view.environmentObject(env)).sizeThatFits(in: CGSize(width: 393, height: CGFloat.greatestFiniteMagnitude)).height
    }

    func testThePressChangesNoHeightAndTheButtonsAreInTheRows() throws {
        let bare = try height([:])
        let one = try height(["actions": buttons])
        XCTAssertGreaterThan(one, bare + 30)
        XCTAssertEqual(try height(["actions": buttons], mark: ChatQuickMark(waiting: "55:yes")), one, accuracy: 0.5)
        XCTAssertEqual(try height(["actions": buttons, "encryption": "omemo"], mark: ChatQuickMark(chosen: "55:yes")), one, accuracy: 0.5)
        XCTAssertEqual(try height(["actions": [["id": "a", "label": .string(String(repeating: "норма ", count: 10))]]]), one, accuracy: 0.5, "a long label is cut")
        let many = JSONValue.array((0 ..< 12).map { ["id": .string("a\($0)"), "label": .string("Норма \($0)")] })
        XCTAssertGreaterThan(try height(["actions": many]), one + 60, "they go to the next lines")
    }

    func testKeysShareALineAsLongAsTheyFitAndFillIt() {
        /// each key's frame, the widths being its label's
        func frames(_ widths: [CGFloat], in width: CGFloat) -> [CGRect] {
            var frames = [CGRect](repeating: .zero, count: widths.count)
            let keys = ChatQuickKeys {
                ForEach(widths.indices, id: \.self) { index in
                    Color.clear.frame(minWidth: 0, idealWidth: widths[index], maxWidth: .infinity, minHeight: 36, maxHeight: 36)
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("keys")) } action: { frames[index] = $0 }
                }
            }
            .frame(width: width)
            .coordinateSpace(.named("keys"))
            let window = UIWindow(frame: CGRect(x: 0, y: 0, width: width, height: 400))
            window.rootViewController = UIHostingController(rootView: keys)
            window.isHidden = false
            window.layoutIfNeeded()
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1))
            return frames
        }
        let even = frames([60, 90], in: 206)
        XCTAssertEqual(even.map(\.width), [100, 100])
        XCTAssertEqual(even[0].minY, even[1].minY)
        let uneven = frames([60, 120], in: 206)
        XCTAssertEqual(uneven.map(\.width), [70, 130], "neither label is cut")
        let wrapped = frames([100, 90, 300], in: 206)
        XCTAssertEqual(wrapped.map(\.width), [100, 100, 206])
        XCTAssertEqual(wrapped[2].minY - wrapped[0].minY, 42)
    }

    func testEachButtonIsSpokenAfterTheMessage() async throws {
        try verifySpeaks()
        let env = AppEnvironment.makeForTesting(transport: FakeTransport())
        let item = try XCTUnwrap(ChatScreenLayout.buildItems([TackyMessage(row(1, ["actions": buttons]))]).compactMap { item -> ChatMessageContainerItem? in
            if case .message(let container) = item { container } else { nil }
        }.first)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: ChatMessageRow(
            avatars: env.avatars, owner: try BareJID("me@example.org"), chat: try BareJID("bot@example.org"), container: item,
            canRetry: false, canReply: true, canReact: true, canEdit: false, canRetract: false, canForward: false,
            allowsPlaintextFallback: false, replyAuthor: "", onRetry: {}, onReply: {}, onOpenReply: {}, onReact: { _ in },
            onEdit: {}, onForward: {}, onDelete: {}, onPlaintextFallback: {}, onCopy: {}
        ).environmentObject(env))
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        try await Task.sleep(for: .seconds(1))
        let spoken = window.spoken()
        let places = ["Норма выдана", "Принять", "Отказаться"].compactMap { words in spoken.firstIndex(where: { $0.contains(words) }) }
        XCTAssertEqual(places.count, 3, "\(spoken)")
        XCTAssertEqual(places, places.sorted(), "\(spoken)")
    }
}
