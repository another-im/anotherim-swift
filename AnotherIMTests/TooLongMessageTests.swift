import Foundation
import XCTest
@testable import AnotherIM

/// Our message over the server's size: no Retry, and Send as a file or in parts, its row gone only once libtacky has them.
@MainActor
final class TooLongMessageTests: XCTestCase {
    private let owner = try! BareJID("me@example.org") // swiftlint:disable:this force_try
    private nonisolated static let error =
        "send: the <message type='chat' id='x'/> element is 270000 bytes written, over the 262144 this stream's server accepts in one element"
    private nonisolated static let words = "*норма* на сегодня\n```\nмясо хорошее\n```"
    private var hold: ChatScreenHold?

    override func tearDown() async throws {
        hold?.disappeared()
        hold = nil
    }

    /// what the backend answers, changed by a test as it goes
    private final class Backend: @unchecked Sendable {
        private let lock = NSLock()
        private var held: [JSONValue] = []
        private var kept = Answers()

        struct Answers {
            var rows: [JSONValue] = []
            /// the chat encrypts its files
            var encrypts = true
            /// the method left unanswered
            var holds = ""
            /// `send_file` is refused
            var refuses = false
            /// a message of more bytes than this is too long
            var takes = Int.max
            /// the backend fails at this `send`, counted from 1
            var breaksAt = 0
        }

        private var sends = 0

        /// a `send`'s stamp, its row stored failed or not; nil where the backend fails
        func store(_ args: JSONValue) -> JSONValue? {
            lock.withLock { () -> JSONValue? in
                sends += 1
                if sends == kept.breaksAt { return nil }
                let body = args["body"].stringValue
                let stamp = 1_780_000_000_000_000 + Int64(sends)
                let refused = body.utf8.count > kept.takes
                kept.rows.append(TooLongMessageTests.row([
                    "timestamp": JSONValue(stamp), "id": .string("p\(sends)"), "content": ["type": "text", "body": .string(body)],
                    "encryption": .string(kept.encrypts ? "omemo" : ""),
                    "server_status": .string(refused ? "failed" : "sent"), "fail_reason": .string(refused ? "too-large" : ""),
                    "error": .string(refused ? TooLongMessageTests.error : "")
                ]))
                return JSONValue(stamp)
            }
        }

        func remove(_ ids: [String]) {
            lock.withLock { kept.rows.removeAll { ids.contains($0["id"].stringValue) } }
        }

        /// `message goto` from the store: the row nearest the date, the older of two, and half the limit either side
        private func around(_ args: JSONValue) -> JSONValue {
            let rows = now.rows
            let date = args["date"].int64Value
            let stamps = rows.map { $0["timestamp"].int64Value }
            guard let at = stamps.indices.min(by: { abs(stamps[$0] - date) < abs(stamps[$1] - date) }) else { return ["messages": .array([]), "anchor": 0] }
            let half = Int(args["limit"].int64Value) / 2
            return ["messages": .array(Array(rows[max(0, at - half) ... min(rows.count - 1, at + half)])), "anchor": JSONValue(stamps[at])]
        }

        var now: Answers {
            get { lock.withLock { kept } }
            set { lock.withLock { kept = newValue } }
        }

        func keep(_ token: JSONValue) {
            lock.withLock { held.append(token) }
        }

        func takeHeld() -> [JSONValue] {
            lock.withLock {
                defer { held = [] }
                return held
            }
        }

        static let put: JSONValue = ["status": 201, "body": "", "url": "https://up.example.org/put/a"]

        func reply(_ frame: FakeTransport.SentFrame) -> JSONValue {
            switch "\(frame.module) \(frame.method)" {
            case "message history": return .array(now.rows)
            case "message goto": return around(frame.args)
            case "blocking list", "chatlist get", "roster get": return .array([])
            case "omemo is_enabled", "message upload_encrypt": return .bool(now.encrypts)
            case "http upload": return Self.put
            case "message upload_slot": return Self.slot(encrypts: now.encrypts)
            default: return .null
            }
        }

        private static func slot(encrypts: Bool) -> JSONValue {
            [
                "put_url": "https://up.example.org/put/a", "get_url": "https://up.example.org/get/a", "headers": .array([]),
                "max_file_size": 0, "encrypt": .bool(encrypts)
            ]
        }
    }

    private nonisolated static func row(_ fields: [String: JSONValue] = [:]) -> JSONValue {
        let row: [String: JSONValue] = [
            "timestamp": 1_780_000_000_000_000, "id": "r1", "own_id": "o1", "is_outgoing": true, "jid": "ann@example.org",
            "from_jid": "me@example.org", "encryption": "omemo", "server_status": "failed", "fail_reason": "too-large",
            "error": .string(error), "content": ["type": "text", "body": .string(words)]
        ]
        return .object(row.merging(fields) { $1 })
    }

    private struct Chat {
        let model: ChatViewModel
        let transport: FakeTransport
        let backend: Backend
    }

    private func open(
        _ rows: [JSONValue], jid: String = "ann@example.org", isRoom: Bool = false, encrypts: Bool = true
    ) async throws -> Chat {
        let backend = Backend()
        backend.now.rows = rows
        backend.now.encrypts = encrypts
        let transport = FakeTransport()
        let env = AppEnvironment.makeForTesting(transport: transport)
        try await env.xmppRuntime().start()
        transport.onSend = { [weak transport] frame in
            guard let token = frame.token else { return }
            if frame.method == backend.now.holds { return backend.keep(token) }
            if frame.method == "send_file", backend.now.refuses { transport?.fail(token, "no"); return }
            if frame.module == "message", frame.method == "send" {
                if let stamp = backend.store(frame.args) { transport?.answer(token, stamp) } else { transport?.fail(token, "no") }
                return
            }
            if frame.module == "message", frame.method == "delete" { backend.remove(frame.args["ids"].arrayValue.map(\.stringValue)) }
            transport?.answer(token, backend.reply(frame))
        }
        let entry = isRoom ? nil : ChatEntry(["jid": .string(jid), "kind": "chat"])
        let model = ChatViewModel(appEnv: env, owner: owner, peer: try BareJID(jid), entry: entry, isRoom: isRoom)
        hold = ChatScreenHold(chat: model)
        hold?.appeared()
        await waitUntil { await MainActor.run { model.messages.count == rows.count } }
        return Chat(model: model, transport: transport, backend: backend)
    }

    private func settle() async {
        try? await Task.sleep(for: .milliseconds(200))
    }

    // MARK: - The words

    func testTheLineSaysItInOurWords() {
        let message = TackyMessage(Self.row())
        XCTAssertTrue(message.isTooLongToSend)
        XCTAssertEqual(ChatFailedLine.reason(message), "Too long for your server")
        XCTAssertFalse(TackyMessage(Self.row(["fail_reason": "delivery"])).isTooLongToSend)
        XCTAssertFalse(TackyMessage(Self.row(["is_outgoing": false])).isTooLongToSend)
        let file: JSONValue = ["type": "media", "caption": "норма", "attachments": [["url": "https://files.x/a.pdf", "name": "a.pdf"]]]
        XCTAssertFalse(TackyMessage(Self.row(["content": file])).isTooLongToSend, "a file is one already")
    }

    func testTheFileHoldsTheWordsAsWrittenAndItsCaptionIsTheFirstLine() throws {
        let file = TackyMessage(Self.row()).asTextFile
        XCTAssertEqual(file.source, .data(Data(Self.words.utf8)))
        XCTAssertEqual(file.size, Int64(Self.words.utf8.count))
        XCTAssertEqual([file.name, file.mime, file.caption], ["message.txt", "text/plain", "*норма* на сегодня"])
        XCTAssertEqual(file.wordsSealed, true)
        XCTAssertEqual(TackyMessage(Self.row(["encryption": ""])).asTextFile.wordsSealed, false)

        XCTAssertEqual(TackyMessage.textFileCaption("  \n норма \nещё"), "норма")
        XCTAssertEqual(TackyMessage.textFileCaption(String(repeating: "я", count: 100)), String(repeating: "я", count: 100))
        XCTAssertEqual(TackyMessage.textFileCaption(String(repeating: "я", count: 101)), String(repeating: "я", count: 100) + "…")
        let long = String(repeating: "я", count: 90) + " " + String(repeating: "ю", count: 90)
        XCTAssertEqual(TackyMessage.textFileCaption(long), String(repeating: "я", count: 90) + "…", "at a word")
        let family = String(repeating: "👨‍👩‍👧", count: 30)
        XCTAssertEqual(TackyMessage.textFileCaption(family), String(repeating: "👨‍👩‍👧", count: 20) + "…", "never inside a character")
    }

    // MARK: - Where it is offered

    func testItIsOfferedInPlaceOfRetry() async throws {
        let chat = try await open([Self.row()])
        let model = chat.model
        await waitUntil { await MainActor.run { model.encryptionSwitch == true } }
        let message = try XCTUnwrap(model.messages.first)
        XCTAssertTrue(model.canSendAsFile(message))
        XCTAssertFalse(model.canRetry(message), "it would be refused again")
        XCTAssertTrue(model.canRetry(TackyMessage(Self.row(["edited": true]))), "shortened, it can go")
        let other = TackyMessage(Self.row(["fail_reason": "delivery"]))
        XCTAssertFalse(model.canSendAsFile(other))
        XCTAssertTrue(model.canRetry(other))
    }

    func testEncryptedWordsAreNotOfferedToAChatInTheClear() async throws {
        let chat = try await open([Self.row()], encrypts: false)
        let model = chat.model
        let transport = chat.transport
        await waitUntil { await MainActor.run { model.encryptionSwitch == false } }
        let message = try XCTUnwrap(model.messages.first)
        XCTAssertFalse(model.canSendAsFile(message))
        XCTAssertTrue(model.canSendAsFile(TackyMessage(Self.row(["encryption": ""]))), "they were in the clear too")
        model.sendAsFile(message)
        await settle()
        XCTAssertTrue(transport.calls("message", "upload_slot").isEmpty)
    }

    func testASecretChatTakesNoFiles() async throws {
        let chat = try await open([], jid: "42+e2e-7@telegram.example.org")
        let model = chat.model
        let message = TackyMessage(Self.row(["encryption": "mtproto"]))
        XCTAssertFalse(model.canSendAsFile(message))
        XCTAssertFalse(model.canRetry(message))
    }

    // MARK: - Sending

    func testTheRowGoesOnlyOnceLibtackyHasTheFile() async throws {
        let chat = try await open([Self.row(["reply_to_id": "r0", "reply_to_ts": 5, "silent": true, "spoiler": true, "spoiler_hint": "мясо"])])
        let model = chat.model
        let transport = chat.transport
        let backend = chat.backend
        await waitUntil { await MainActor.run { model.encryptionSwitch == true } }
        let message = try XCTUnwrap(model.messages.first)
        backend.now.holds = "send_file"
        model.sendAsFile(message)
        await waitUntil { !transport.calls("message", "send_file").isEmpty }
        model.sendAsFile(message)
        await settle()
        XCTAssertEqual(transport.calls("message", "upload_slot").count, 1, "asked twice, sent once")
        XCTAssertTrue(transport.calls("message", "delete").isEmpty, "not before libtacky has it")

        let sent = try XCTUnwrap(transport.last("message", "send_file")).args
        XCTAssertTrue(sent["url"].stringValue.hasPrefix("aesgcm://up.example.org/get/a#"))
        XCTAssertEqual(sent["name"], "message.txt")
        XCTAssertEqual(sent["mime"], "text/plain")
        XCTAssertEqual(sent["caption"], "*норма* на сегодня")
        XCTAssertEqual(sent["reply_to_id"], "r0")
        XCTAssertTrue(sent["silent"].boolValue)
        XCTAssertTrue(sent["spoiler"].boolValue)
        XCTAssertEqual(sent["spoiler_hint"], "мясо")

        backend.takeHeld().forEach { transport.answer($0, 2) }
        await waitUntil { !transport.calls("message", "delete").isEmpty }
        XCTAssertEqual(transport.last("message", "delete")?.args, ["acc": "me@example.org", "chat": "ann@example.org", "ids": ["r1"]])
        await waitUntil { await MainActor.run { model.pendingUploads.isEmpty } }
    }

    func testARefusedFileKeepsTheWordsAndGoesAgain() async throws {
        let chat = try await open([Self.row()])
        let model = chat.model
        let transport = chat.transport
        let backend = chat.backend
        await waitUntil { await MainActor.run { model.encryptionSwitch == true } }
        let message = try XCTUnwrap(model.messages.first)
        backend.now.refuses = true
        model.sendAsFile(message)
        await waitUntil { await MainActor.run { model.pendingUploads.first?.error != nil } }
        await settle()
        XCTAssertTrue(transport.calls("message", "delete").isEmpty)
        XCTAssertNotNil(model.lastError)

        backend.now.refuses = false
        model.sendAsFile(message)
        await waitUntil { !transport.calls("message", "delete").isEmpty }
        XCTAssertEqual(transport.calls("message", "send_file").count, 2)
        await waitUntil { await MainActor.run { model.pendingUploads.isEmpty } }
    }

    func testEncryptedWordsNeverGoUpInTheClear() async throws {
        let chat = try await open([Self.row()])
        let model = chat.model
        let transport = chat.transport
        let backend = chat.backend
        await waitUntil { await MainActor.run { model.encryptionSwitch == true } }
        backend.now.encrypts = false
        model.sendAsFile(try XCTUnwrap(model.messages.first))
        await waitUntil { await MainActor.run { model.pendingUploads.first?.error != nil } }
        await settle()
        XCTAssertEqual(model.pendingUploads.first?.error, "Not sent: the message was encrypted, this chat no longer is")
        XCTAssertTrue(transport.calls("http", "upload").isEmpty)
        XCTAssertTrue(transport.calls("message", "send_file").isEmpty)
        XCTAssertTrue(transport.calls("message", "delete").isEmpty)
    }

    func testEncryptedWordsAreNotSharedOnceTheChatIsInTheClear() async throws {
        let chat = try await open([Self.row()])
        let model = chat.model
        let transport = chat.transport
        let backend = chat.backend
        await waitUntil { await MainActor.run { model.encryptionSwitch == true } }
        backend.now.holds = "upload"
        model.sendAsFile(try XCTUnwrap(model.messages.first))
        await waitUntil { !transport.calls("http", "upload").isEmpty }
        backend.now.encrypts = false
        backend.takeHeld().forEach { transport.answer($0, Backend.put) }
        await waitUntil { await MainActor.run { model.pendingUploads.first?.error != nil } }
        XCTAssertTrue(transport.calls("message", "send_file").isEmpty, "the link carries the key")
        XCTAssertTrue(transport.calls("message", "delete").isEmpty)
    }

    func testAMessageEditedMeanwhileStays() async throws {
        let chat = try await open([Self.row()])
        let model = chat.model
        let transport = chat.transport
        let backend = chat.backend
        await waitUntil { await MainActor.run { model.encryptionSwitch == true } }
        backend.now.holds = "send_file"
        model.sendAsFile(try XCTUnwrap(model.messages.first))
        await waitUntil { !transport.calls("message", "send_file").isEmpty }
        let edited = Self.row(["edited": true, "edited_ts": 9, "content": ["type": "text", "body": "короче"]])
        backend.now.rows = [edited]
        transport.emit("message", "Edited", ["acc": "me@example.org", "jid": "ann@example.org", "message": edited])
        await waitUntil { await MainActor.run { model.messages.first?.body == "короче" } }
        backend.takeHeld().forEach { transport.answer($0, 2) }
        await waitUntil { await MainActor.run { model.pendingUploads.isEmpty } }
        await settle()
        XCTAssertTrue(transport.calls("message", "delete").isEmpty)
    }

    func testAGroupsMessageGoesToTheGroup() async throws {
        let room = "team@conference.example.org?join"
        let row = Self.row(["jid": .string(room), "from_jid": "team@conference.example.org/me", "encryption": ""])
        let chat = try await open([row], jid: "team@conference.example.org", isRoom: true, encrypts: false)
        let model = chat.model
        let transport = chat.transport
        let message = try XCTUnwrap(model.messages.first)
        await waitUntil { await MainActor.run { model.canSendAsFile(message) } }
        model.sendAsFile(message)
        await waitUntil { !transport.calls("message", "delete").isEmpty }
        XCTAssertEqual(transport.last("message", "send_file")?.args["chat"], .string(room))
        XCTAssertEqual(transport.last("message", "send_file")?.args["url"], "https://up.example.org/get/a")
        XCTAssertEqual(transport.last("message", "delete")?.args["chat"], .string(room))
    }
}

// MARK: - In parts

extension TooLongMessageTests {
    private nonisolated static let long = paragraphs(5)

    /// each a part of its own
    private nonisolated static func paragraphs(_ count: Int) -> String {
        (1 ... count).map { "Абзац \($0). " + String(repeating: "норма ", count: 1000) }.joined(separator: "\n\n")
    }

    private nonisolated static func longRow(_ fields: [String: JSONValue] = [:]) -> JSONValue {
        row(["content": ["type": "text", "body": .string(long)]].merging(fields) { $1 })
    }

    private func bodies(_ chat: Chat) -> [String] {
        chat.transport.calls("message", "send").map { $0.args["body"].stringValue }
    }

    private func openSealed(_ row: JSONValue) async throws -> (chat: Chat, message: TackyMessage) {
        let chat = try await open([row])
        await waitUntil { await MainActor.run { chat.model.encryptionSwitch == true } }
        return (chat, try XCTUnwrap(chat.model.messages.first))
    }

    func testTheButtonsAreOfferedWhereTheyWork() async throws {
        let (chat, long) = try await openSealed(Self.longRow())
        let model = chat.model
        XCTAssertEqual(model.partCount(long), 5)
        XCTAssertTrue(model.canSendAsFile(long))
        XCTAssertEqual(model.partCount(TackyMessage(Self.row(["id": "r2"]))), 0, "one part is no split")
        XCTAssertEqual(model.partCount(TackyMessage(Self.longRow(["fail_reason": "delivery"]))), 0)
        XCTAssertFalse(model.canRetry(TackyMessage(Self.longRow([
            "edited": true, "error": "over the 20000 this stream's server accepts"
        ]))), "edited, still too long")
    }

    func testMoreThanTenPartsGoAsAFileOnly() async throws {
        let (chat, _) = try await openSealed(Self.longRow())
        let model = chat.model
        let ten = TackyMessage(Self.row(["id": "r10", "content": ["type": "text", "body": .string(Self.paragraphs(10))]]))
        XCTAssertEqual(model.partCount(ten), 10)
        let eleven = TackyMessage(Self.row(["id": "r11", "content": ["type": "text", "body": .string(Self.paragraphs(11))]]))
        XCTAssertEqual(LongMessage.split(eleven.body, bytes: LongMessage.partMax).count, 11)
        XCTAssertEqual(model.partCount(eleven), 0)
        XCTAssertTrue(model.canSendAsFile(eleven))
        model.split(eleven)
        await settle()
        XCTAssertTrue(bodies(chat).isEmpty)
    }

    func testTheRowIsDrawnAgainAsItsButtonsComeAndGo() async throws {
        let chat = try await open([Self.longRow()], encrypts: false)
        let model = chat.model
        await waitUntil { await MainActor.run { model.encryptionSwitch == false } }
        let rules = model.markedItems.compactMap { if case .message(let row) = $0 { row.config.longRules } else { nil } }
        XCTAssertEqual(rules.map(\.canSeal), [false])
        XCTAssertEqual(model.partCount(try XCTUnwrap(model.messages.first)), 0, "encrypted words, a chat in the clear")
    }

    func testThePartsGoInOrderAndThenTheRow() async throws {
        let row = Self.longRow(["reply_to_id": "r0", "reply_to_ts": 5, "silent": true, "spoiler": true, "spoiler_hint": "мясо"])
        let (chat, message) = try await openSealed(row)
        chat.model.split(message)
        chat.model.split(message)
        chat.model.sendAsFile(message)
        await waitUntil { !chat.transport.calls("message", "delete").isEmpty }
        let sent = chat.transport.calls("message", "send").map(\.args)
        XCTAssertEqual(sent.map { $0["body"].stringValue }, LongMessage.split(Self.long, bytes: LongMessage.partMax))
        XCTAssertEqual(sent.map { $0["reply_to_id"].stringValue }, ["r0", "", "", "", ""])
        XCTAssertTrue(sent.allSatisfy { $0["silent"].boolValue && $0["spoiler_hint"].stringValue == "мясо" })
        XCTAssertEqual(chat.transport.calls("message", "delete").map { $0.args["ids"] }, [["r1"]])
        XCTAssertTrue(chat.transport.calls("message", "upload_slot").isEmpty)
        XCTAssertTrue(chat.transport.calls("chats", "draft").isEmpty, "what is being typed stays")
    }

    func testABrokenSplitGoesOnWithThePartsNotSent() async throws {
        let (chat, message) = try await openSealed(Self.longRow())
        chat.backend.now.breaksAt = 3
        chat.model.split(message)
        await waitUntil { await MainActor.run { chat.model.lastError != nil } }
        await settle()
        XCTAssertTrue(chat.transport.calls("message", "delete").isEmpty, "the words are not lost")
        XCTAssertEqual(bodies(chat).count, 3)

        chat.model.split(message)
        await waitUntil { !chat.transport.calls("message", "delete").isEmpty }
        let parts = LongMessage.split(Self.long, bytes: LongMessage.partMax)
        XCTAssertEqual(bodies(chat), Array(parts[0 ... 2]) + Array(parts[2 ... 4]), "the third was never stored")
    }

    func testAFirstPartRefusedIsCutSmaller() async throws {
        let (chat, message) = try await openSealed(Self.longRow())
        chat.backend.now.takes = 9000
        chat.model.split(message)
        await waitUntil { chat.transport.calls("message", "delete").count == 2 }
        let half = LongMessage.split(Self.long, bytes: LongMessage.partMax / 2)
        XCTAssertEqual(Array(bodies(chat).dropFirst()), half)
        XCTAssertEqual(chat.transport.calls("message", "delete").map { $0.args["ids"] }, [["p1"], ["r1"]])
        XCTAssertEqual(chat.backend.now.rows.map { $0["content"]["body"].stringValue }, half)
    }

    func testPartsNeverTakenLeaveTheFileAlone() async throws {
        let (chat, message) = try await openSealed(Self.longRow())
        chat.backend.now.takes = 100
        chat.model.split(message)
        await waitUntil { await MainActor.run { chat.model.lastError != nil } }
        XCTAssertEqual(chat.model.lastError, "Not split: even a part is too long for your server")
        XCTAssertEqual(bodies(chat).count, 2, "a quarter of the size would be more than ten parts")
        XCTAssertEqual(chat.backend.now.rows.map { $0["id"].stringValue }, ["r1"], "only the words themselves are left")
        XCTAssertEqual(chat.model.partCount(message), 0)
        XCTAssertTrue(chat.model.canSendAsFile(message))
    }

    func testEncryptedWordsStopWhenTheChatNoLongerEncrypts() async throws {
        let (chat, message) = try await openSealed(Self.longRow())
        chat.backend.now.encrypts = false
        chat.model.split(message)
        await waitUntil { await MainActor.run { chat.model.lastError != nil } }
        XCTAssertEqual(chat.model.lastError, "Not sent: the message was encrypted, this chat no longer is")
        XCTAssertTrue(bodies(chat).isEmpty)
        XCTAssertTrue(chat.transport.calls("message", "delete").isEmpty)
    }

    func testAGroupsPartsGoToTheGroup() async throws {
        let room = "team@conference.example.org?join"
        let row = Self.longRow(["jid": .string(room), "from_jid": "team@conference.example.org/me", "encryption": ""])
        let chat = try await open([row], jid: "team@conference.example.org", isRoom: true, encrypts: false)
        let message = try XCTUnwrap(chat.model.messages.first)
        await waitUntil { await MainActor.run { chat.model.partCount(message) == 5 } }
        chat.model.split(message)
        await waitUntil { !chat.transport.calls("message", "delete").isEmpty }
        XCTAssertEqual(chat.transport.calls("message", "send").map { $0.args["chat"] }, Array(repeating: .string(room), count: 5))
    }
}
