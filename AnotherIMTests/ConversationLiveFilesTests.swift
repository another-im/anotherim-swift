import AnotherModels
import Foundation
import XCTest
@testable import AnotherIM

/// A 1×1 PNG, a picture the attachment pipeline can read.
private let onePixelPNG = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII="

/// The slot `message upload_slot` hands out, and a PUT that takes the bytes.
private func answerUploads(_ answers: Answers) {
    answers["message upload_slot"] = [
        "put_url": "https://up.example.org/put/f", "get_url": "https://up.example.org/get/f", "headers": [], "max_file_size": 0, "encrypt": false
    ]
    answers["http upload"] = ["status": 201, "body": "", "url": "https://up.example.org/put/f"]
}

/// A `http download` that writes the bytes where the backend was told to.
private func downloaded(_ frame: FakeTransport.SentFrame) -> JSONValue {
    let path = frame.args["path"].stringValue
    try? Data("hello".utf8).write(to: URL(fileURLWithPath: path))
    return ["status": 200, "path": .string(path), "size": 5, "url": frame.args["url"]]
}

/// `ConversationClient.live`, the files: a share through its slot, several
/// pictures as an album, voice and round video notes, and a row's file
/// fetched into the store as the screen watches.
@MainActor
final class ConversationFilesLiveTests: XCTestCase {
    private let me = "me@example.org"
    private var alice: ChatID { ChatID(account: me, jid: "alice@example.org") }

    /// A file of `bytes` in a folder of its own, removed after the test.
    private func file(_ name: String, _ bytes: Data = Data("hello".utf8)) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ConversationFilesLiveTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent(name)
        try bytes.write(to: url)
        return url
    }

    private func picture(_ name: String) throws -> URL {
        try file(name, try XCTUnwrap(Data(base64Encoded: onePixelPNG)))
    }

    private func outgoing(_ url: URL, _ mime: String) -> OutgoingFile {
        OutgoingFile(url: url, name: url.lastPathComponent, mime: mime, size: 5)
    }

    func testAFileGoesUpThroughItsSlotAndOutWithTheCaption() async throws {
        let answers = Answers()
        answerUploads(answers)
        let (env, transport, _) = try await liveEnvironment(answers)
        let client = ConversationClient.live(env, context: LiveConversations(env))

        try await client.sendFiles(alice, [outgoing(try file("a.txt"), "text/plain")], "look")
        XCTAssertEqual(transport.args("message", "upload_slot")["chat"].stringValue, "alice@example.org")
        XCTAssertEqual(transport.calls("http", "upload").count, 1)
        let sent = transport.args("message", "send_file")
        XCTAssertEqual(sent["chat"].stringValue, "alice@example.org")
        XCTAssertEqual(sent["url"].stringValue, "https://up.example.org/get/f")
        XCTAssertEqual(sent["name"].stringValue, "a.txt")
        XCTAssertEqual(sent["caption"].stringValue, "look")

        try await client.sendFiles(alice, [outgoing(try file("b.txt"), "text/plain"), outgoing(try file("c.pdf"), "application/pdf")], "both")
        let shares = transport.calls("message", "send_file").dropFirst()
        XCTAssertEqual(shares.map { $0.args["name"].stringValue }, ["b.txt", "c.pdf"], "not pictures: one by one")
        XCTAssertEqual(shares.map { $0.args["caption"] }, ["both", .null], "the caption with the first")
        XCTAssertTrue(transport.calls("message", "send_album").isEmpty)

        try await client.sendFiles(alice, [outgoing(try file("d.txt"), "text/plain")], "")
        XCTAssertEqual(transport.args("message", "send_file")["caption"], .null)
    }

    func testPicturesTogetherAreOneAlbumWithTheCaption() async throws {
        let answers = Answers()
        answerUploads(answers)
        let (env, transport, _) = try await liveEnvironment(answers)
        let client = ConversationClient.live(env, context: LiveConversations(env))

        try await client.sendFiles(alice, [outgoing(try picture("a.png"), "image/png"), outgoing(try picture("b.png"), "image/png")], "trip")
        let album = transport.args("message", "send_album")
        XCTAssertEqual(album["files"].arrayValue.count, 2)
        XCTAssertEqual(album["caption"].stringValue, "trip")
        XCTAssertEqual(album["chat"].stringValue, "alice@example.org")
        XCTAssertTrue(transport.calls("message", "send_file").isEmpty)
    }

    func testAFileThatCannotBeReadOrGoUpThrows() async throws {
        let answers = Answers()
        answerUploads(answers)
        let (env, transport, _) = try await liveEnvironment(answers)
        let client = ConversationClient.live(env, context: LiveConversations(env))

        do {
            try await client.sendFiles(alice, [outgoing(try file("empty.txt", Data()), "text/plain")], "")
            XCTFail("an empty file is refused")
        } catch {}
        XCTAssertTrue(transport.calls("message", "upload_slot").isEmpty, "before anything is asked")

        answers.refuse("message upload_slot", "file too large")
        let refused = await expectXMPPError { try await client.sendFiles(alice, [outgoing(try file("big.txt"), "text/plain")], "") }
        XCTAssertEqual(refused, XMPPError(.backend, "file too large"))
        XCTAssertTrue(transport.calls("message", "send_file").isEmpty)
    }

    func testVoiceAndRoundVideoNotesGoWithTheirKindAndLength() async throws {
        let answers = Answers()
        answerUploads(answers)
        let (env, transport, _) = try await liveEnvironment(answers)
        let client = ConversationClient.live(env, context: LiveConversations(env))

        try await client.sendVoice(alice, try file("note.ogg"), 2.5)
        var sent = transport.args("message", "send_file")
        XCTAssertEqual(sent["kind"].stringValue, "voice")
        XCTAssertEqual(sent["duration"].intValue, 2500)
        try await client.sendVideoNote(alice, try file("round.mp4"), 1.25)
        sent = transport.args("message", "send_file")
        XCTAssertEqual(sent["kind"].stringValue, "video_note")
        XCTAssertEqual(sent["duration"].intValue, 1250)

        answers.refuse("message upload_slot", "not-allowed")
        let voice = await expectXMPPError { try await client.sendVoice(alice, try file("again.ogg"), 1) }
        XCTAssertEqual(voice, XMPPError(.backend, "not-allowed"))
        let video = await expectXMPPError { try await client.sendVideoNote(alice, try file("again.mp4"), 1) }
        XCTAssertEqual(video, XMPPError(.backend, "not-allowed"))
    }

    func testARowsFileIsFetchedIntoTheStoreAsTheScreenWatches() async throws {
        let answers = Answers()
        answers.set("http download") { frame in downloaded(frame) }
        let (env, transport, _) = try await liveEnvironment(answers)
        let client = ConversationClient.live(env, context: LiveConversations(env))
        let url = "https://files.example.org/\(UUID().uuidString).txt"
        answers["message history"] = [
            wireRow(1, ["type": "media", "attachments": [["url": .string(url), "name": "a.txt", "mime": "text/plain", "size": 5]]]),
            wireRow(2)
        ]
        let page = try await client.history(alice, .latest, .initial)
        let row = page[0]

        let before = await client.media(alice, row, 0)
        XCTAssertEqual(before, .remote)
        let outside = await client.media(alice, row, 3)
        XCTAssertEqual(outside, .remote, "no file at that index")
        await settle()
        XCTAssertTrue(transport.calls("http", "download").isEmpty, "a stranger's file waits for a tap")

        let changes = Collected(client.mediaChanges(alice, row, 0))
        defer { changes.stop() }
        await settle()
        await client.fetchMedia(alice, row, 0)
        XCTAssertEqual(transport.args("http", "download")["url"].stringValue, url)
        let after = await client.media(alice, row, 0)
        guard case .loaded(let fileURL, _) = after else { return XCTFail("loaded, not \(after)") }
        XCTAssertEqual(try Data(contentsOf: fileURL), Data("hello".utf8))
        await waitUntil { await changes.values.contains(after) }
        XCTAssertEqual(changes.values.first, .loading(0))

        let none = Collected(client.mediaChanges(alice, page[1], 0))
        await settle()
        XCTAssertTrue(none.values.isEmpty, "a row with no file: nothing to watch")
        none.stop()
        await client.fetchMedia(alice, page[1], 0)
        XCTAssertEqual(transport.calls("http", "download").count, 1)
    }

    func testAFetchTheServerRefusesIsAFailure() async throws {
        let answers = Answers()
        answers.refuse("http download", "forbidden")
        let (env, _, _) = try await liveEnvironment(answers)
        let client = ConversationClient.live(env, context: LiveConversations(env))
        answers["message history"] = [wireRow(1, ["type": "media", "attachments": [["url": .string("https://files.example.org/\(UUID().uuidString).txt"), "size": 5]]])]
        let page = try await client.history(alice, .latest, .initial)
        let row = try XCTUnwrap(page.first)

        await client.fetchMedia(alice, row, 0)
        let state = await client.media(alice, row, 0)
        guard case .failed = state else { return XCTFail("failed, not \(state)") }
    }
}

/// `ConversationClient.live`, the rest of the composer's: polls, stickers,
/// the scheduler, link previews and the settings it reads.
@MainActor
final class ConversationExtrasLiveTests: XCTestCase {
    private let me = "me@example.org"
    private var alice: ChatID { ChatID(account: me, jid: "alice@example.org") }

    private func client(_ env: AppEnvironment) -> ConversationClient {
        ConversationClient.live(env, context: LiveConversations(env))
    }

    func testAVoteAndAClosedPollGoByThePollsID() async throws {
        let (env, transport, answers) = try await liveEnvironment()
        let client = client(env)

        try await client.vote(alice, "p1", [0, 2])
        XCTAssertEqual(transport.args("polls", "vote")["choices"], [0, 2])
        XCTAssertEqual(transport.args("polls", "vote")["id"].stringValue, "p1")
        XCTAssertEqual(transport.args("polls", "vote")["jid"].stringValue, "alice@example.org")
        try await client.closePoll(alice, "p1")
        XCTAssertEqual(transport.args("polls", "close")["id"].stringValue, "p1")

        answers.refuse("polls vote", "closed")
        answers.refuse("polls close", "not yours")
        let vote = await expectXMPPError { try await client.vote(alice, "p1", []) }
        XCTAssertEqual(vote, XMPPError(.backend, "closed"))
        let close = await expectXMPPError { try await client.closePoll(alice, "p1") }
        XCTAssertEqual(close, XMPPError(.backend, "not yours"))
    }

    func testTheStickerPacksAreTheAccountsAndTheCataloguesTheServers() async throws {
        let answers = Answers()
        answers["stickers packs"] = [[
            "id": "p", "name": "Pack",
            "stickers": [["id": "s1", "name": "😀", "url": "https://example.org/s1.png", "hash": "", "mime": "image/png"], ["id": "s2", "url": "", "hash": "", "mime": ""]]
        ]]
        answers["stickers catalogue"] = [["id": "c", "name": "Cats", "summary": "Meow", "held": false, "uri": "xmpp:example.org?;node=cats", "stickers": []]]
        let (env, transport, _) = try await liveEnvironment(answers)
        let client = client(env)

        let packs = await client.stickerPacks(me)
        XCTAssertEqual(packs, [StickerPack(
            id: "p", name: "Pack", summary: "",
            stickers: [StickerPack.Sticker(id: "s1", name: "😀", url: URL(string: "https://example.org/s1.png")), StickerPack.Sticker(id: "s2")],
            held: true, uri: ""
        )])
        let catalogue = try await client.stickerCatalogue(me)
        XCTAssertEqual(catalogue, [StickerPack(id: "c", name: "Cats", summary: "Meow", held: false, uri: "xmpp:example.org?;node=cats")])

        try await client.importStickers(me, "xmpp:example.org?;node=cats")
        XCTAssertEqual(transport.args("stickers", "import_pack")["uri"].stringValue, "xmpp:example.org?;node=cats")
        try await client.removeStickers(me, "p")
        XCTAssertEqual(transport.args("stickers", "remove_pack")["id"].stringValue, "p")
        try await client.sendSticker(alice, "p", "s1")
        let sent = transport.args("stickers", "send")
        XCTAssertEqual(sent["jid"].stringValue, "alice@example.org")
        XCTAssertEqual(sent["pack_id"].stringValue, "p")
        XCTAssertEqual(sent["sticker_id"].stringValue, "s1")

        for method in ["packs", "catalogue", "import_pack", "remove_pack", "send"] {
            answers.refuse("stickers \(method)", "no pubsub")
        }
        let none = await client.stickerPacks(me)
        XCTAssertEqual(none, [], "the account's packs: none when refused")
        let catalogueRefused = await expectXMPPError { try await client.stickerCatalogue(me) }
        XCTAssertEqual(catalogueRefused, XMPPError(.backend, "no pubsub"))
        let imported = await expectXMPPError { try await client.importStickers(me, "x") }
        XCTAssertEqual(imported, XMPPError(.backend, "no pubsub"))
        let removed = await expectXMPPError { try await client.removeStickers(me, "p") }
        XCTAssertEqual(removed, XMPPError(.backend, "no pubsub"))
        let sticker = await expectXMPPError { try await client.sendSticker(alice, "p", "s1") }
        XCTAssertEqual(sticker, XMPPError(.backend, "no pubsub"))
    }

    func testTheScheduledMessagesTheirTimesAndTheSchedulersRefusals() async throws {
        let answers = Answers()
        answers["schedule list"] = [
            wireRow(50, ["type": "text", "body": "later"], ["is_outgoing": true, "scheduled_at": 2_000_000]),
            wireRow(51, ["type": "text", "body": "late"], ["is_outgoing": true, "server_status": "failed", "error": "too late"]),
            wireRow(52, ["type": "text", "body": "failed"], ["is_outgoing": true, "server_status": "failed"])
        ]
        let (env, transport, _) = try await liveEnvironment(answers)
        let client = client(env)

        let scheduled = try await client.scheduledMessages(alice)
        XCTAssertEqual(scheduled.map(\.key), [50, 51, 52])
        XCTAssertEqual(scheduled.map(\.date), [Date(microseconds: 2_000_000), Date(microseconds: 51), Date(microseconds: 52)], "its time, else its stamp")
        XCTAssertEqual(scheduled.map(\.failed), [nil, "too late", ""])
        XCTAssertEqual(scheduled.first?.preview.text, "later")
        XCTAssertEqual(transport.args("schedule", "list")["chat"].stringValue, "alice@example.org")

        try await client.sendScheduledNow(alice, 50)
        XCTAssertEqual(transport.args("schedule", "send_now")["timestamp"].int64Value, 50)
        try await client.cancelScheduled(alice, 51)
        XCTAssertEqual(transport.args("schedule", "cancel")["timestamp"].int64Value, 51)

        for method in ["list", "send_now", "cancel"] {
            answers.refuse("schedule \(method)", "not-allowed")
        }
        let list = await expectXMPPError { try await client.scheduledMessages(alice) }
        XCTAssertEqual(list, XMPPError(.backend, "not-allowed"))
        let now = await expectXMPPError { try await client.sendScheduledNow(alice, 50) }
        XCTAssertEqual(now, XMPPError(.backend, "not-allowed"))
        let cancel = await expectXMPPError { try await client.cancelScheduled(alice, 50) }
        XCTAssertEqual(cancel, XMPPError(.backend, "not-allowed"))
    }

    func testALinksPreviewIsTheSitesCardWithItsPicture() async throws {
        let answers = Answers()
        answers["linkmeta preview"] = ["url": "https://example.org/page", "title": "Title", "description": "About", "site": "Example", "image": "data:text/plain,hi"]
        let (env, transport, _) = try await liveEnvironment(answers)
        let client = client(env)
        let asked = try XCTUnwrap(URL(string: "https://example.org/p?x=1"))

        let card = try await client.previewLink(alice, asked)
        XCTAssertEqual(card, LinkPreview(url: try XCTUnwrap(URL(string: "https://example.org/page")), title: "Title", summary: "About", site: "Example", image: Data("hi".utf8)))
        XCTAssertEqual(transport.args("linkmeta", "preview")["url"].stringValue, "https://example.org/p?x=1")

        answers["linkmeta preview"] = ["url": ""]
        let bare = try await client.previewLink(alice, asked)
        XCTAssertEqual(bare, LinkPreview(url: asked), "no url said: the one asked about")

        answers.refuse("linkmeta preview", "unreachable")
        do {
            _ = try await client.previewLink(alice, asked)
            XCTFail("a refusal throws")
        } catch {}
    }

    func testTheSettingsTheComposerReadsAreTheApps() async throws {
        let (env, _, _) = try await liveEnvironment()
        let client = client(env)
        XCTAssertEqual(client.filesAllowed(), env.attachmentSettings.accessFromFiles)
        XCTAssertEqual(client.focusesOnOpen(), env.interfaceSettings.chatAutofocus)
        XCTAssertEqual(client.attachesLinkPreviews(), env.privacySettings.linkPreviews == "always")
    }
}
