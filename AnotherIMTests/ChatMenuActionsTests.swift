import Foundation
import XCTest
@testable import AnotherIM

/// What the chat's menus ask of libtacky beside the rows: Clear history…, the links in the words and the join from a call invite.
@MainActor
final class ChatMenuActionsTests: XCTestCase {
    private let owner = try! BareJID("me@example.org") // swiftlint:disable:this force_try

    private func model(jid: String = "ann@example.org") async throws -> (ChatViewModel, FakeTransport) {
        let transport = FakeTransport()
        let env = AppEnvironment.makeForTesting(transport: transport)
        try await env.xmppRuntime().start()
        transport.answerRequests { frame in
            switch (frame.module, frame.method) {
            case ("message", "clear_history"): return 3
            default: return .null
            }
        }
        let entry = ChatEntry(["jid": .string(jid), "kind": "chat"])
        return (ChatViewModel(appEnv: env, owner: owner, peer: try BareJID(jid), entry: entry), transport)
    }

    func testClearHistoryClearsTheChatAndIsNotOfferedInASecretOne() async throws {
        let (model, transport) = try await model()
        XCTAssertTrue(model.canClearHistory)
        await model.clearHistory()
        XCTAssertEqual(transport.last("message", "clear_history")?.args, ["acc": "me@example.org", "chat": "ann@example.org"])
        let (secret, _) = try await self.model(jid: "42+e2e-7@telegram.example.org")
        XCTAssertFalse(secret.canClearHistory)
    }

    func testALinkInTheWordsOpensWhomOrWhatItNames() async throws {
        let (model, _) = try await model()
        let bob = TackyTypes.Mention(begin: 0, end: 3, jid: "bob@example.org", uri: "xmpp:bob@example.org")
        XCTAssertEqual(model.linkTarget(try XCTUnwrap(BodyLinks.mentionURL(bob))), .contact(try BareJID("bob@example.org")))
        let me = TackyTypes.Mention(begin: 0, end: 2, jid: "me@example.org", uri: "xmpp:me@example.org")
        XCTAssertEqual(model.linkTarget(try XCTUnwrap(BodyLinks.mentionURL(me))), .nothing)
        XCTAssertEqual(model.linkTarget(try XCTUnwrap(URL(string: "xmpp:room@conf.example.org?join"))), .xmpp("xmpp:room@conf.example.org?join"))
        XCTAssertEqual(model.linkTarget(try XCTUnwrap(URL(string: "https://example.org"))), .system)
        XCTAssertEqual(model.nickMentions(in: "@ann hi"), [], "no room, no nicks")
    }
}

extension ChatMenuActionsTests {
    func testAChangeRefusedAfterItWentSaysWhichAndWhy() async throws {
        let (model, transport) = try await model()
        let hold = ChatScreenHold(chat: model)
        hold.appeared()
        defer { hold.disappeared() }
        let refusals: [(fields: TackyArgs, words: String)] = [
            (["change": "edit", "condition": "not-acceptable", "error": "Too old"], "Edit not sent: Too old"),
            (["change": "edit", "condition": "too-large", "error": "send: the <message/> element is"], "Edit not sent: Too long for your server"),
            (["condition": "not-acceptable", "error": ""], "Edit not sent: not-acceptable"),
            (["change": "retract", "condition": "encrypt", "error": "No keys"], "Message not deleted: No keys"),
            (["change": "reaction", "condition": "forbidden", "error": "Muted"], "Reaction not sent: Muted")
        ]
        try await Task.sleep(for: .milliseconds(200))
        for refusal in refusals {
            var event: TackyArgs = ["acc": "me@example.org", "jid": "ann@example.org", "id": "r1", "timestamp": 1]
            event.merge(refusal.fields) { $1 }
            transport.emit("message", "<EditRefused>", event)
            await waitUntil { await MainActor.run { model.lastError == refusal.words } }
            XCTAssertEqual(model.lastError, refusal.words)
        }
        model.clearLastError()
        transport.emit("message", "<EditRefused>", ["acc": "me@example.org", "jid": "bob@example.org", "change": "edit", "error": "no"])
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertNil(model.lastError, "another chat's")
    }

    func testAMessageTooLargeToReadIsNeitherForwardedNorEdited() async throws {
        let (model, _) = try await model()
        await model.start()
        defer { model.stop() }
        func ours(_ encryption: String) -> TackyMessage {
            TackyMessage([
                "id": "r1", "timestamp": 1, "is_outgoing": true, "server_status": "sent", "encryption": .string(encryption),
                "content": ["type": "text", "body": "[A message here was too large to be read.]"]
            ])
        }
        XCTAssertTrue(model.canForward(ours("")))
        XCTAssertTrue(model.canEdit(ours("")))
        XCTAssertFalse(model.canForward(ours("unreadable:too-large")))
        XCTAssertFalse(model.canEdit(ours("unreadable:too-large")))
        XCTAssertTrue(model.canReply(ours("unreadable:too-large")))
    }

    func testAMessageWaitingForItsKeyIsNeitherForwardedNorEdited() async throws {
        let (model, _) = try await model()
        await model.start()
        defer { model.stop() }
        func ours(_ unreadable: String) -> TackyMessage {
            TackyMessage([
                "id": "r1", "timestamp": 1, "is_outgoing": true, "server_status": "sent", "encryption": "omemo", "unreadable": .string(unreadable),
                "content": ["type": "text", "body": "[OMEMO] Waiting for the key of the sender's device"]
            ])
        }
        XCTAssertTrue(model.canForward(ours("")))
        XCTAssertTrue(model.canEdit(ours("")))
        XCTAssertFalse(model.canForward(ours("sealed")))
        XCTAssertFalse(model.canEdit(ours("sealed")))
        XCTAssertTrue(model.canReply(ours("sealed")))
    }

    func testAMessageThatDidNotOpenIsNeitherForwardedNorEdited() async throws {
        let (model, _) = try await model()
        await model.start()
        defer { model.stop() }
        for unopened in TackyMessage.Unopened.allCases {
            let ours = TackyMessage([
                "id": "r1", "timestamp": 1, "is_outgoing": true, "server_status": "sent", "encryption": "omemo",
                "content": ["type": "text", "body": .string(unopened.rawValue)]
            ])
            XCTAssertFalse(model.canForward(ours))
            XCTAssertFalse(model.canEdit(ours))
        }
    }

    func testAnEncryptedFileNotSentIsNotOfferedInTheClear() async throws {
        let (model, transport) = try await model()
        func failed(_ content: JSONValue, forwarded: String = "", encryption: String = "omemo", reason: String = "encrypt") -> TackyMessage {
            TackyMessage([
                "id": "r1", "timestamp": 1, "is_outgoing": true, "server_status": "failed", "fail_reason": .string(reason),
                "encryption": .string(encryption), "forward_author": .string(forwarded), "content": content
            ])
        }
        func files(_ urls: String..., kind: String = "") -> JSONValue {
            ["type": "media", "caption": "норма", "attachments": .array(urls.map { ["url": .string($0), "kind": .string(kind)] })]
        }
        let sealed = "aesgcm://up.example.org/a/norma.jpg#00", clear = "https://up.example.org/a/norma.jpg"
        let refused = [
            failed(files(sealed)), failed(files(sealed, sealed)), failed(files(clear, sealed)), failed(files(sealed, kind: "voice")),
            failed(files("AESGCM://up.example.org/a#00")), failed(files("aescbc://up.example.org/a#00"), forwarded: "Ann"),
            failed(["type": "text", "body": .string("норма: " + sealed)])
        ]
        for message in refused {
            XCTAssertFalse(model.allowsPlaintextFallback(message), "\(message.attachments.map(\.url)) \(message.body)")
            XCTAssertTrue(model.canRetry(message))
            model.sendUnencrypted(message)
        }
        let text = failed(["type": "text", "body": "норма"])
        XCTAssertTrue(model.allowsPlaintextFallback(text))
        XCTAssertTrue(model.allowsPlaintextFallback(failed(files(clear))), "a file that went up in the clear goes")
        XCTAssertFalse(model.allowsPlaintextFallback(failed(["type": "text", "body": "норма"], encryption: "")))
        XCTAssertFalse(model.allowsPlaintextFallback(failed(["type": "text", "body": "норма"], reason: "upload")))

        model.sendUnencrypted(text)
        await waitUntil { !transport.calls("message", "resend").isEmpty }
        XCTAssertEqual(transport.calls("message", "resend").count, 1, "the text alone")
    }

    private func invite(_ room: String, voice: Bool = false) -> TackyMessage {
        TackyMessage(["timestamp": 1, "id": "m1", "content": [
            "type": "call_invite", "room": .string(room), "inviter": "ann@example.org", "state": "pending", "voice": .bool(voice)
        ]])
    }

    /// refuse every `groupcall join` with these words
    private func refuseJoins(_ transport: FakeTransport, _ why: String) {
        transport.onSend = { [weak transport] frame in
            guard let token = frame.token else { return }
            if frame.module == "groupcall", frame.method == "join" { transport?.fail(token, why) } else { transport?.answer(token, .null) }
        }
    }

    /// the yes to "Call without encryption?" hands back the invite it was asked for once joined, so a voice channel's
    /// call opens its own screen, and only once
    func testTheYesToACallWithoutEncryptionHandsBackItsInvite() async throws {
        let (model, _) = try await model(jid: "voice.team@muc2.example")
        let nothing = await model.joinCallWithoutEncryption()
        XCTAssertNil(nothing)
        model.clearJoinAsk = ChatViewModel.ClearJoinAsk(message: invite("voice.team@muc2.example", voice: true), video: false)
        let answer = await model.joinCallWithoutEncryption()
        let joined = try XCTUnwrap(answer)
        XCTAssertEqual(joined.callInvite?.voice, true)
        XCTAssertEqual(joined.callInvite?.room, "voice.team@muc2.example")
        XCTAssertNil(model.clearJoinAsk)
        let again = await model.joinCallWithoutEncryption()
        XCTAssertNil(again)
    }

    /// the call screen opens only for a join that went out: a failed one opens nothing, and the yes to a refused
    /// clear call that fails too hands back nothing
    func testAJoinFromAnInviteOpensTheCallOnlyOnceItWentOut() async throws {
        let (model, transport) = try await model(jid: "room@conf.example.org")
        let room = invite("room@conf.example.org")
        let joined = await model.joinFromInvite(room, video: false)
        XCTAssertTrue(joined)
        refuseJoins(transport, "not connected")
        let failed = await model.joinFromInvite(room, video: false)
        XCTAssertFalse(failed)
        XCTAssertNil(model.clearJoinAsk)
        model.clearJoinAsk = ChatViewModel.ClearJoinAsk(message: room, video: false)
        let yes = await model.joinCallWithoutEncryption()
        XCTAssertNil(yes)
    }

    /// a join refused as one that could not be encrypted opens nothing and asks
    func testAJoinRefusedForEncryptionAsksInsteadOfOpeningTheCall() async throws {
        let (model, transport) = try await model(jid: "room@conf.example.org")
        refuseJoins(transport, "TACKY GROUPCALL ENCRYPTED")
        let room = invite("room@conf.example.org")
        let joined = await model.joinFromInvite(room, video: true)
        XCTAssertFalse(joined)
        XCTAssertEqual(model.clearJoinAsk, ChatViewModel.ClearJoinAsk(message: room, video: true))
    }
}

extension ChatMenuActionsTests {
    private func file(_ name: String, mime: String = "image/jpeg") -> TackyAttachment {
        TackyAttachment(["url": .string("https://files.example.net/" + name), "mime": .string(mime), "name": .string(name)])
    }

    private func titles(_ entries: [KitMenuEntry]) -> [String] {
        entries.compactMap { if case .item(let item) = $0 { item.title } else { nil } }
    }

    private func acts(_ attachment: TackyAttachment, _ state: AttachmentState) -> [KitMenuItem] {
        ChatAttachmentActions.items(attachment, state: state, open: nil, fetch: {}, cancel: {}, save: { _ in }, share: { _ in }, remove: {})
    }

    /// one file's acts stand in the message menu as they are; several files get only Save all, of every file that can
    /// be read, loaded or not, with the glyph Save has
    func testOneFileHasItsActsAndSeveralOnlySaveAll() throws {
        let photo = file("a.jpg")
        let document = file("b.pdf", mime: "application/pdf")
        let loaded = AttachmentState.loaded(fileURL: URL(fileURLWithPath: "/tmp/a.jpg"), previewURL: nil)
        var asked: [[String]] = []
        let one = ChatAttachmentActions.entries([photo], state: { _ in loaded }, items: acts, saveAll: { asked.append($0.map(\.name)) })
        XCTAssertEqual(titles(one), titles(acts(photo, loaded).map { .item($0) }))
        XCTAssertTrue(ChatAttachmentActions.entries([photo], state: { _ in nil }, items: acts, saveAll: { _ in }).isEmpty)

        let states: [String: AttachmentState] = [photo.url: loaded, document.url: .loading(fraction: 0.5)]
        let two = ChatAttachmentActions.entries([photo, document], state: { states[$0.url] }, items: acts, saveAll: { asked.append($0.map(\.name)) })
        guard two.count == 1, case .item(let save) = two[0] else { return XCTFail("one line") }
        XCTAssertEqual(save.id, "file.saveAll")
        XCTAssertEqual(save.title, "Save all")
        XCTAssertEqual(save.systemImage, ChatAttachmentActions.saveGlyph)
        XCTAssertTrue(save.children.isEmpty)
        save.action?()
        XCTAssertEqual(asked, [["a.jpg", "b.pdf"]])

        // the same when no bubble showed a state yet
        let unknown = ChatAttachmentActions.entries([photo, document], state: { _ in nil }, items: acts, saveAll: { _ in })
        XCTAssertEqual(unknown.count, 1)
    }

    /// a picture with nothing to draw yet shows the plain ground under its round, its glyph only once nothing is over it
    func testThePicturesGlyphIsNeverUnderARound() {
        let loaded = AttachmentState.loaded(fileURL: URL(fileURLWithPath: "/tmp/a.jpg"), previewURL: nil)
        for state: AttachmentState in [.notLoaded, .loading(fraction: 0), .loading(fraction: 0.4), .failed("gone")] {
            XCTAssertFalse(ChatMediaBox.showsGlyph(state, isVideo: false), "\(state)")
        }
        XCTAssertTrue(ChatMediaBox.showsGlyph(loaded, isVideo: false))
        XCTAssertFalse(ChatMediaBox.showsGlyph(loaded, isVideo: true), "under its play round")
    }
}
