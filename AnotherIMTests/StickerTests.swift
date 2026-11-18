import Foundation
import XCTest
@testable import AnotherIM

/// Stickers (XEP-0449) after anotherim-js: the `stickers` frames, the
/// picker's rules (search, recents, tabs, sections), a received sticker
/// row's marks, and the account's library over a fake backend.
final class StickerTests: XCTestCase {
    static let packJSON: JSONValue = [
        "id": "P1", "name": "Cats", "summary": "Meow", "held": 1,
        "uri": "xmpp:ann@example.org?pubsub;action=retrieve;node=urn:xmpp:stickers:0;item=P1",
        "stickers": [
            ["id": "s1", "hash": "sha-256:s1", "mime": "image/webp", "name": "😺", "suggest": ["cat", "happy"], "url": "https://up.example/1.webp"],
            ["id": "s2", "hash": "sha-256:s2", "mime": "image/png", "name": "😾", "url": "https://up.example/2.png"]
        ]
    ]

    static var pack: TackyTypes.StickerPack {
        TackyTypes.StickerPack(fromWire: packJSON)
    }

    private static func sticker(_ id: String, name: String = "", suggest: [String] = []) -> TackyTypes.Sticker {
        TackyTypes.Sticker(hash: "sha-256:" + id, id: id, mime: "image/webp", name: name, suggest: suggest)
    }

    private func makeAPI() async throws -> (TackyAPI, FakeTransport) {
        let (backend, transport) = try await makeBackend()
        return (TackyAPI(backend: backend), transport)
    }

    // MARK: - Frames

    func testSendNamesTheAccountTheChatThePackAndTheSticker() async throws {
        let (api, transport) = try await makeAPI()
        transport.answerRequests { _ in 1_700_000_000_000_000 }

        let stamp = try await api.stickerSend("ann@example.org", jid: "bob@example.org", packID: "P1", stickerID: "s1")
        XCTAssertEqual(stamp, 1_700_000_000_000_000)
        let frame = try XCTUnwrap(transport.last("stickers", "send"))
        XCTAssertNotNil(frame.token)
        XCTAssertEqual(frame.args, ["acc": "ann@example.org", "jid": "bob@example.org", "pack_id": "P1", "sticker_id": "s1"])

        _ = try await api.stickerSend("ann@example.org", jid: "room@muc.example.org", packID: "P1", stickerID: "s2", at: 42, silent: true)
        XCTAssertEqual(
            transport.last("stickers", "send")?.args,
            ["acc": "ann@example.org", "jid": "room@muc.example.org", "pack_id": "P1", "sticker_id": "s2", "at": 42, "silent": 1]
        )
    }

    /// The user, 2026-11-18: "replies with stickers do not work". A sticker
    /// sent over a reply banner names the answered row, as words do.
    func testSendAsAReplyNamesTheAnsweredRow() async throws {
        let (api, transport) = try await makeAPI()
        transport.answerRequests { _ in 1_700_000_000_000_001 }

        _ = try await api.stickerSend("ann@example.org", jid: "room@muc.example.org", packID: "P1", stickerID: "s1", replyToTimestamp: 1_700_000_000_000_000)
        XCTAssertEqual(
            transport.last("stickers", "send")?.args,
            ["acc": "ann@example.org", "jid": "room@muc.example.org", "pack_id": "P1", "sticker_id": "s1", "reply_to_ts": 1_700_000_000_000_000]
        )
    }

    /// A quoted sticker says its emoji and "Sticker", in a bubble's quote
    /// (libtacky's `reply_kind`) and in the composer's banner alike.
    func testAQuotedStickerIsItsEmojiAndSticker() {
        XCTAssertEqual(ChatReplyPreview.stickerQuote("😺"), "😺 Sticker")
        XCTAssertEqual(ChatReplyPreview.stickerQuote(" 👋🏽 "), "👋🏽 Sticker")
        XCTAssertEqual(ChatReplyPreview.stickerQuote("cat"), "Sticker")
        XCTAssertEqual(ChatReplyPreview.stickerQuote(""), "Sticker")
    }

    func testPacksAndCatalogueReadAsPacks() async throws {
        let (api, transport) = try await makeAPI()
        transport.answerRequests { _ in [Self.packJSON] }

        let packs = try await api.stickerPacks("ann@example.org")
        XCTAssertEqual(packs.map(\.id), ["P1"])
        XCTAssertEqual(packs.first?.stickers.map(\.id), ["s1", "s2"])
        XCTAssertEqual(packs.first?.stickers.first?.suggest, ["cat", "happy"])
        XCTAssertEqual(transport.last("stickers", "packs")?.args, ["acc": "ann@example.org"])

        _ = try await api.stickerCatalogue("ann@example.org")
        XCTAssertEqual(transport.last("stickers", "catalogue")?.args, ["acc": "ann@example.org"])
        _ = try await api.stickerCatalogue("ann@example.org", refresh: true)
        XCTAssertEqual(transport.last("stickers", "catalogue")?.args, ["acc": "ann@example.org", "refresh": 1])
    }

    func testPackManagementFrames() async throws {
        let (api, transport) = try await makeAPI()
        transport.answerRequests { frame in
            let reply: JSONValue = switch frame.method {
            case "fetch_pack": Self.packJSON
            case "remove": ["pack_id": "P2"]
            default: "ok"
            }
            return reply
        }
        let uri = "xmpp:bob@example.org?pubsub;action=retrieve;node=urn:xmpp:stickers:0;item=P1"

        let fetched = try await api.stickerFetchPack("ann@example.org", uri: uri)
        XCTAssertEqual(fetched.name, "Cats")
        XCTAssertEqual(transport.last("stickers", "fetch_pack")?.args, ["acc": "ann@example.org", "uri": .string(uri)])

        try await api.stickerImportPack("ann@example.org", uri: uri)
        XCTAssertEqual(transport.last("stickers", "import_pack")?.args, ["acc": "ann@example.org", "uri": .string(uri)])

        try await api.stickerRemovePack("ann@example.org", id: "P1")
        XCTAssertEqual(transport.last("stickers", "remove_pack")?.args, ["acc": "ann@example.org", "id": "P1"])

        try await api.stickerAdd("ann@example.org", url: "https://up.example/x.png")
        XCTAssertEqual(transport.last("stickers", "add")?.args, ["acc": "ann@example.org", "url": "https://up.example/x.png"])

        let renamed = try await api.stickerRemove("ann@example.org", packID: "P1", stickerID: "s1")
        XCTAssertEqual(renamed, "P2")
        XCTAssertEqual(transport.last("stickers", "remove")?.args, ["acc": "ann@example.org", "pack_id": "P1", "sticker_id": "s1"])

        // The bare id is taken too, as anotherim-js takes it.
        transport.answerRequests { _ in "P3" }
        let bare = try await api.stickerRemove("ann@example.org", packID: "P2", stickerID: "s2")
        XCTAssertEqual(bare, "P3")
    }

    // MARK: - A received sticker

    func testAStickerRowMarksItsFileAStickerAndNamesItsPack() {
        let row = TackyMessage([
            "timestamp": 1, "sticker": 1, "sticker_pack": "P1",
            "sticker_pack_uri": "xmpp:bob@example.org?pubsub;action=retrieve;node=urn:xmpp:stickers:0;item=P1",
            "content": ["type": "media", "caption": "😺",
                "attachments": [["url": "https://up.example/1.webp", "type": "image", "mime": "image/webp"]]]
        ])
        XCTAssertTrue(row.isSticker)
        XCTAssertEqual(row.attachments.map(\.isSticker), [true])
        XCTAssertFalse(row.isCaptioned)
        XCTAssertTrue(row.stickerPackURI.hasPrefix("xmpp:bob@example.org?"))

        let picture = TackyMessage([
            "timestamp": 2,
            "content": ["type": "media", "attachments": [["url": "https://up.example/p.jpg", "type": "image"]]]
        ])
        XCTAssertFalse(picture.isSticker)
        XCTAssertEqual(picture.attachments.map(\.isSticker), [false])
        XCTAssertEqual(picture.stickerPackURI, "")
    }

    // MARK: - Rules

    func testSearchMatchesTheNameAndTheSuggestionsCaseAside() {
        let sticker = Self.sticker("a", name: "Thumbs", suggest: ["+1", "Yes"])
        XCTAssertTrue(StickerRules.matches(sticker, query: ""))
        XCTAssertTrue(StickerRules.matches(sticker, query: "thumb"))
        XCTAssertTrue(StickerRules.matches(sticker, query: " yes "))
        XCTAssertTrue(StickerRules.matches(sticker, query: "+1"))
        XCTAssertFalse(StickerRules.matches(sticker, query: "no"))
    }

    func testRecentsComeFirstOnceAndAreCut() {
        var ids: [String] = []
        for index in 0 ..< 30 {
            ids = StickerRules.remembering("s\(index)", in: ids)
        }
        XCTAssertEqual(ids.count, StickerRules.recentsMax)
        XCTAssertEqual(ids.first, "s29")
        ids = StickerRules.remembering("s20", in: ids)
        XCTAssertEqual(ids.first, "s20")
        XCTAssertEqual(ids.filter { $0 == "s20" }.count, 1)

        XCTAssertEqual(StickerRules.recentsKey("ann@example.org"), "sticker_recents.ann@example.org")
        XCTAssertEqual(StickerRules.recentIDs(fromSetting: #"["b","a",3]"#), ["b", "a"])
        XCTAssertEqual(StickerRules.recentIDs(fromSetting: ""), [])
        XCTAssertEqual(StickerRules.recentIDs(fromSetting: "{}"), [])
        XCTAssertEqual(StickerRules.recentIDs(fromSetting: StickerRules.settingText(recentIDs: ["x", "y"])), ["x", "y"])
    }

    func testRecentsKeepOnlyWhatIsStillHeld() {
        let recents = StickerRules.recents(["s2", "gone", "s1"], in: [Self.pack])
        XCTAssertEqual(recents.map(\.sticker.id), ["s2", "s1"])
        XCTAssertEqual(recents.map(\.pack.id), ["P1", "P1"])
    }

    func testTheShownTabFallsBackToTheClockThenTheFirstPack() {
        let packs = [Self.pack]
        XCTAssertEqual(StickerRules.shownTab(picked: nil, packs: packs, hasRecents: true), .recent)
        XCTAssertEqual(StickerRules.shownTab(picked: nil, packs: packs, hasRecents: false), .pack("P1"))
        XCTAssertEqual(StickerRules.shownTab(picked: .recent, packs: packs, hasRecents: false), .pack("P1"))
        XCTAssertEqual(StickerRules.shownTab(picked: .pack("P1"), packs: packs, hasRecents: true), .pack("P1"))
        XCTAssertEqual(StickerRules.shownTab(picked: .pack("gone"), packs: packs, hasRecents: false), .pack("P1"))
        XCTAssertNil(StickerRules.shownTab(picked: nil, packs: [], hasRecents: false))
    }

    func testSectionsAreTheTabOrEveryPacksMatches() {
        let packs = [Self.pack]
        let recents = StickerRules.recents(["s2"], in: packs)

        let tab = StickerRules.sections(packs: packs, recents: recents, tab: .pack("P1"), query: "", recentTitle: "Recent")
        XCTAssertEqual(tab.map(\.title), ["Cats"])
        XCTAssertEqual(tab.first?.items.map(\.sticker.id), ["s1", "s2"])

        let clock = StickerRules.sections(packs: packs, recents: recents, tab: .recent, query: "", recentTitle: "Recent")
        XCTAssertEqual(clock.map(\.title), ["Recent"])
        XCTAssertEqual(clock.first?.items.map(\.sticker.id), ["s2"])

        let found = StickerRules.sections(packs: packs, recents: recents, tab: .recent, query: "happy", recentTitle: "Recent")
        XCTAssertEqual(found.map(\.title), ["Cats"])
        XCTAssertEqual(found.first?.items.map(\.sticker.id), ["s1"])

        XCTAssertEqual(StickerRules.sections(packs: packs, recents: recents, tab: nil, query: "dog", recentTitle: "Recent"), [])
    }

    func testThePackOwnerIsTheJIDItsURINames() {
        XCTAssertEqual(StickerRules.packOwner("xmpp:bob@example.org?pubsub;action=retrieve;node=urn:xmpp:stickers:0;item=X"), "bob@example.org")
        XCTAssertEqual(StickerRules.packOwner("XMPP:pubsub.example.org?pubsub"), "pubsub.example.org")
        XCTAssertEqual(StickerRules.packOwner("xmpp:a%40b.example"), "a@b.example")
        XCTAssertEqual(StickerRules.packOwner("https://example.org/pack.xml"), "")
        XCTAssertEqual(StickerRules.packOwner(nil), "")
    }

    func testHeldAndOwnPicturesGoByTheAccountsOwnList() {
        var other = Self.pack
        other.id = "P9"
        other.held = true
        XCTAssertTrue(StickerRules.holds(other, ownPacks: nil))
        XCTAssertFalse(StickerRules.holds(other, ownPacks: [Self.pack]))
        XCTAssertTrue(StickerRules.holds(Self.pack, ownPacks: [Self.pack]))

        // A pack's id is the publisher's word; a URL is ours only when our own list names it.
        XCTAssertTrue(StickerRules.ownsURL("https://up.example/1.webp", ownPacks: [Self.pack]))
        XCTAssertFalse(StickerRules.ownsURL("https://evil.example/1.webp", ownPacks: [Self.pack]))
    }

    func testOnlyAStillPictureIsFetched() {
        XCTAssertTrue(StickerRules.isStill(mime: "image/webp", url: "https://x/a.webp"))
        XCTAssertTrue(StickerRules.isStill(mime: "", url: "https://x/a.png"))
        XCTAssertFalse(StickerRules.isStill(mime: "video/webm", url: "https://x/a.webm"))
        XCTAssertFalse(StickerRules.isStill(mime: "application/x-tgsticker", url: "https://x/a"))
        XCTAssertFalse(StickerRules.isStill(mime: "", url: "https://x/a.tgs"))
    }

    // MARK: - The library

    @MainActor
    func testTheLibraryReadsSendsRemembersAndRereadsOnPacksChanged() async throws {
        let (runtime, transport) = try await makeRuntime()
        transport.answerRequests { frame in
            let reply: JSONValue = switch "\(frame.module) \(frame.method)" {
            case "stickers packs": [Self.packJSON]
            case "setting get": #"["s2"]"#
            case "stickers send": 7
            default: ""
            }
            return reply
        }
        let library = StickerLibrary(account: "ann@example.org") { runtime }
        library.start()
        await waitUntil { await MainActor.run { library.packs != nil && library.recentIDs == ["s2"] } }
        XCTAssertEqual(library.packs?.map(\.id), ["P1"])
        XCTAssertEqual(library.recents.map(\.sticker.id), ["s2"])
        XCTAssertEqual(transport.last("setting", "get")?.args, ["key": "sticker_recents.ann@example.org"])

        let item = try XCTUnwrap(library.packs?.first.map { PackSticker(pack: $0, sticker: $0.stickers[0]) })
        try await library.send(item, to: "bob@example.org")
        XCTAssertEqual(
            transport.last("stickers", "send")?.args,
            ["acc": "ann@example.org", "jid": "bob@example.org", "pack_id": "P1", "sticker_id": "s1"]
        )
        XCTAssertEqual(library.recentIDs, ["s1", "s2"])
        try await library.send(item, to: "bob@example.org", replyToTimestamp: 42)
        XCTAssertEqual(
            transport.last("stickers", "send")?.args,
            ["acc": "ann@example.org", "jid": "bob@example.org", "pack_id": "P1", "sticker_id": "s1", "reply_to_ts": 42]
        )
        await waitUntil { transport.last("setting", "set") != nil }
        XCTAssertEqual(
            transport.last("setting", "set")?.args,
            ["key": "sticker_recents.ann@example.org", "value": #"["s1","s2"]"#]
        )

        let reads = transport.calls("stickers", "packs").count
        transport.emit("stickers", "PacksChanged", ["acc": "someone@example.org"])
        transport.emit("stickers", "<PacksChanged>", ["acc": "ann@example.org"])
        await waitUntil { transport.calls("stickers", "packs").count == reads + 1 }
        await settle()
        XCTAssertEqual(transport.calls("stickers", "packs").count, reads + 1)
    }

    @MainActor
    func testAFailedReadLeavesTheListEmptyAndSaysWhy() async throws {
        let (runtime, transport) = try await makeRuntime()
        transport.onSend = { [weak transport] frame in
            guard let token = frame.token else { return }
            if frame.method == "packs" {
                transport?.fail(token, "item-not-found")
            } else {
                transport?.answer(token, "")
            }
        }
        let library = StickerLibrary(account: "ann@example.org") { runtime }
        await library.read()
        XCTAssertEqual(library.packs, [])
        XCTAssertNotNil(library.error)
    }
}
