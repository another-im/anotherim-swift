import AnotherModels
import Foundation
import XCTest
@testable import AnotherIM

/// One-to-one messages between testman001 and testman052 on the live server.
final class MessagingE2ETests: E2ETestCase {
    func testATextReachesThePeerAndItsReceiptAndReadMarkerComeBack() async throws {
        let session = try await session()
        let api = await session.api
        // A displayed marker goes only to a peer that can see our presence.
        let before = try await session.rosterSnapshot()
        addTeardownBlock {
            try await session.restoreRoster(before)
        }
        try await session.befriend()
        let (me, peer) = (session.first, session.second)
        let mark = await session.mark()
        let body = uniqueBody("text")

        _ = try await api.messageSend(me, chat: peer, body: body)
        let got = try await session.received(body, by: peer, in: me, since: mark)
        XCTAssertFalse(got.isOutgoing)
        let mine = try await session.ownRow(body, account: me, chat: peer)

        _ = try await session.row(account: me, chat: peer, "the receipt of “\(body)”") { row in
            row.timestamp == mine.timestamp && ["received", "delivered", "displayed", "read"].contains(row.remoteStatus)
        }
        await api.messageMarkDisplayed(peer, chat: me, timestamp: got.timestamp)
        _ = try await session.row(account: me, chat: peer, "the read marker of “\(body)”") { row in
            row.timestamp == mine.timestamp && ["displayed", "read"].contains(row.remoteStatus)
        }
    }

    func testAnEditAndARetractionReachThePeer() async throws {
        let session = try await session()
        let api = await session.api
        let (me, peer) = (session.first, session.second)
        let mark = await session.mark()
        let body = uniqueBody("to edit")
        let edited = body + " (edited)"

        _ = try await api.messageSend(me, chat: peer, body: body)
        let got = try await session.received(body, by: peer, in: me, since: mark)
        let mine = try await session.ownRow(body, account: me, chat: peer)

        await api.messageEdit(me, chat: peer, timestamp: mine.timestamp, body: edited)
        let correction = try await session.waitFor("\(peer) sees the correction", since: mark) { event -> TackyMessage? in
            guard event.account?.rawValue == peer, case .messageEdited(let jid, let message) = event.kind, jid == me, message.body == edited else { return nil }
            return message
        }
        XCTAssertEqual(correction.timestamp, got.timestamp)
        XCTAssertTrue(correction.edited)

        await api.messageRetract(me, chat: peer, timestamp: mine.timestamp)
        _ = try await session.waitFor("\(peer) sees the retraction", since: mark) { event -> Bool? in
            guard event.account?.rawValue == peer, case .messageRetracted(let jid, let timestamp, _, _) = event.kind else { return nil }
            return jid == me && timestamp == got.timestamp ? true : nil
        }
        let row = try await session.row(account: peer, chat: me, "the retracted row") { $0.timestamp == got.timestamp }
        XCTAssertTrue(row.retracted)
    }

    func testAReactionOfThePeerReachesTheSender() async throws {
        let session = try await session()
        let api = await session.api
        let (me, peer) = (session.first, session.second)
        let mark = await session.mark()
        let body = uniqueBody("to react to")

        _ = try await api.messageSend(me, chat: peer, body: body)
        let got = try await session.received(body, by: peer, in: me, since: mark)
        let mine = try await session.ownRow(body, account: me, chat: peer)

        try await api.messageReact(peer, chat: me, timestamp: got.timestamp, emoji: "👍")
        let reaction = try await session.waitFor("\(me) sees the reaction", since: mark) { event -> TackyReaction? in
            guard event.account?.rawValue == me, case .messageReactions(let jid, let timestamp, let reactions) = event.kind else { return nil }
            guard jid == peer, timestamp == mine.timestamp else { return nil }
            return reactions["👍"]
        }
        XCTAssertFalse(reaction.mine)
    }

    func testAFileUploadedOverHTTPReachesThePeerWithTheSameBytes() async throws {
        let session = try await session()
        let api = await session.api
        let (me, peer) = (session.first, session.second)
        let mark = await session.mark()
        let name = "e2e-\(UUID().uuidString.prefix(8)).bin"
        let bytes = Data((0 ..< 3000).map { _ in UInt8.random(in: 0 ... 255) })
        let transfers = TackyTransfers(api: api)
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("e2e-file-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: scratch) }

        // The app's own way (AttachmentService): a slot, the PUT, the share; sealed when the slot says encrypt.
        let slot = try await api.messageUploadSlot(me, chat: peer, name: name, size: Int64(bytes.count), mime: "application/octet-stream")
        let putURL = try XCTUnwrap(URL(string: slot.putURL))
        var shareURL = slot.getURL
        var upload = bytes
        if slot.encrypt {
            let secret = try AttachmentCipher.makeSecret()
            upload = try AttachmentCipher.seal(bytes, secret: secret)
            shareURL = AttachmentCipher.shareURL(getURL: slot.getURL, secret: secret)
        }
        let uploadURL = scratch.appendingPathComponent("upload")
        try upload.write(to: uploadURL)
        try await transfers.upload(
            fileURL: uploadURL, to: putURL, headers: slot.headers, contentType: "application/octet-stream",
            account: try BareJID(me)
        ) { _ in }
        await api.messageSendFile(me, chat: peer, url: shareURL, name: name, size: Int64(bytes.count), mime: "application/octet-stream")

        let got = try await session.waitFor("\(peer) gets \(name)", since: mark) { event -> TackyAttachment? in
            guard event.account?.rawValue == peer, case .messageNew(let jid, let message) = event.kind, jid == me else { return nil }
            return message.attachments.first { $0.name == name }
        }
        XCTAssertEqual(got.url, shareURL)
        let downloadURL = scratch.appendingPathComponent("download")
        let parsed = AttachmentCipher.parse(got.url)
        let source = try XCTUnwrap(parsed?.httpsURL ?? URL(string: got.url))
        try await transfers.download(from: source, to: downloadURL, maximumByteCount: 0, account: try BareJID(peer), automatic: false) { _ in }
        var downloaded = try Data(contentsOf: downloadURL)
        if let secret = parsed?.secret {
            downloaded = try AttachmentCipher.open(downloaded, secret: secret)
        }
        XCTAssertEqual(downloaded, bytes)
    }

    // Issues #11 and #9: libtacky files a chat under the exact spelling it is
    // given, so the app lowercases the bare JID (ChatID) before it asks.
    func testAChatAddressedWithCapitalsIsTheSameChatAsTheLowercaseOne() async throws {
        let session = try await session()
        let api = await session.api
        let (me, peer) = (session.first, session.second)
        let mark = await session.mark()
        let lower = uniqueBody("lowercase")
        let upper = uniqueBody("capitals")
        let typed = ChatID(account: "TestMan001@Another.IM", jid: "TestMan052@Another.IM")
        XCTAssertEqual(typed.account, me)
        XCTAssertEqual(typed.jid, peer)

        _ = try await api.messageSend(me, chat: peer, body: lower)
        _ = try await api.messageSend(typed.account, chat: typed.jid, body: upper)
        _ = try await session.received(lower, by: peer, in: me, since: mark)
        _ = try await session.received(upper, by: peer, in: me, since: mark)
        _ = try await session.ownRow(lower, account: me, chat: peer)
        _ = try await session.ownRow(upper, account: me, chat: peer)

        let chats = try await api.chatList(me).filter { $0.jid.lowercased() == peer }
        XCTAssertEqual(chats.map(\.jid), [peer])
    }

    // Issue #9: the history is kept across a restart of the backend.
    func testTheHistoryIsStillThereAfterARestart() async throws {
        let session = try await session()
        let api = await session.api
        let (me, peer) = (session.first, session.second)
        let mark = await session.mark()
        let body = uniqueBody("before the restart")

        _ = try await api.messageSend(me, chat: peer, body: body)
        _ = try await session.received(body, by: peer, in: me, since: mark)
        _ = try await session.ownRow(body, account: me, chat: peer)

        try await session.restart()

        let restarted = await session.api
        let mine = try await restarted.messageHistory(me, chat: peer, limit: 30, tag: "e2e")
        XCTAssertTrue(mine.contains { $0.body == body && $0.isOutgoing }, "\(me)'s history: \(mine.suffix(5).map(\.body))")
        let theirs = try await restarted.messageHistory(peer, chat: me, limit: 30, tag: "e2e")
        XCTAssertTrue(theirs.contains { $0.body == body && !$0.isOutgoing }, "\(peer)'s history: \(theirs.suffix(5).map(\.body))")
        let chats = try await restarted.chatList(me)
        XCTAssertTrue(chats.contains { $0.jid == peer })
    }

    func testAnOmemoMessageDecryptsOnThePeersDevice() async throws {
        let session = try await session()
        let api = await session.api
        let (me, peer) = (session.first, session.second)
        let state = try await api.backend.request(TackyWire.Omemo.chatState(acc: me, jid: peer))
        XCTAssertTrue(state["enabled"].boolValue, "OMEMO is off for \(peer): \(state.serialized())")
        let mark = await session.mark()
        let body = uniqueBody("encrypted")

        _ = try await api.messageSend(me, chat: peer, body: body)
        let got = try await session.received(body, by: peer, in: me, since: mark)
        XCTAssertEqual(got.encryption, "omemo")
        XCTAssertEqual(got.unreadable, "")
        let mine = try await session.ownRow(body, account: me, chat: peer)
        XCTAssertEqual(mine.encryption, "omemo")
    }
}
