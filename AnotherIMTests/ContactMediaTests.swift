import XCTest
@testable import AnotherIM

/// A chat's media at the foot of a card (item 18): what loads by itself and what is read ahead.
@MainActor
final class ContactMediaTests: XCTestCase {
    /// a contact's card fetches the pictures not here yet, as their bubbles would: under the backend's sender rule
    func testAContactsCardFetchesItsMediaByItself() async throws {
        let sent = try await fetchesOnCard { model in
            model.autoFetches = true
            await model.activate()
        }
        XCTAssertEqual(sent.count, 2)
        XCTAssertTrue(sent.allSatisfy { $0.args["auto"] == 1 && $0.args["from"] == "ann@example.org" })
    }

    /// a card turning out to be a contact's fetches what it already shows
    func testACardThatBecomesAContactsFetchesWhatItShows() async throws {
        let sent = try await fetchesOnCard { model in
            await model.activate()
            model.autoFetches = true
        }
        XCTAssertEqual(sent.count, 2)
    }

    /// the grid's height is whole points at any width, so the list's row never flips by a point (iOS 26 layout loop)
    func testTheGridIsWholePointsHighAtAFractionalWidth() {
        let width = 1201.0 / 3
        XCTAssertEqual(ContactMediaGrid.rowHeight(width), 132)
        XCTAssertEqual(ContactMediaGrid.height(count: 28, width: width), 10 * 132 + 9)
        XCTAssertEqual(ContactMediaGrid.height(count: 1, width: width), 132)
        XCTAssertEqual(ContactMediaGrid.height(count: 0, width: width), 0)
        XCTAssertEqual(ContactMediaGrid.cellWidth(width) * 3 + 2, width, accuracy: 0.0001)
    }

    /// the viewer names a 1:1 chat's peer as the chat does, never by address; a room's sender by nick
    func testThePhotoViewerNamesTheSender() {
        func sender(from: String, nick: String = "", outgoing: Bool = false, peerName: String?) -> String {
            let message = TackyMessage(.object(["from_jid": .string(from), "nick": .string(nick), "is_outgoing": .bool(outgoing)]))
            return PhotoViewerItem(message: message, attachment: TackyAttachment(.object([:])), peerName: peerName).sender
        }
        XCTAssertEqual(sender(from: "ann@example.org", peerName: "Ann"), "Ann")
        XCTAssertEqual(sender(from: "me@example.org", outgoing: true, peerName: "Ann"), String(localized: .chatMessageYou))
        XCTAssertEqual(sender(from: "team@conf.example.org/ben", nick: "ben", peerName: nil), "ben")
    }

    /// the viewer pages older to newer, a message's pictures from its first to its last, on pages read later too
    func testThePhotoViewerPagesAnAlbumFromItsFirstPicture() async throws {
        func row(_ stamp: Int, _ names: [String]) -> JSONValue {
            let files: [JSONValue] = names.map { ["url": .string("https://x/\($0).jpg"), "mime": "image/jpeg", "type": "image"] }
            return ["timestamp": .number(Double(stamp)), "from_jid": "ann@example.org", "content": ["type": "media", "attachments": .array(files)]]
        }
        let older = [row(2, ["c1", "c2"]), row(1, ["d"])]
        let newest = [row(100, ["after"]), row(99, ["a1", "a2", "a3"])] + (3 ... 60).reversed().map { row($0, ["p\($0)"]) }
        let transport = FakeTransport()
        transport.answerRequests { frame in
            guard frame.module == "message", frame.method == "media" else { return .null }
            return .array(frame.args["before"] == 3 ? older : newest)
        }
        let runtime = try AppEnvironment.makeForTesting(transport: transport).xmppRuntime()
        try await runtime.start()
        let album = TackyMessage(newest[1])
        let source = try await PhotoViewerSource(
            opened: PhotoViewerItem(message: album, attachment: album.attachments[0], peerName: "Ann"),
            api: runtime.api, owner: BareJID("me@example.org"), chat: "ann@example.org"
        )
        func names() -> [String] {
            source.items.map { $0.attachment.url.replacingOccurrences(of: "https://x/", with: "").replacingOccurrences(of: ".jpg", with: "") }
        }
        await source.loadAround()
        XCTAssertEqual(Array(names().suffix(5)), ["p60", "a1", "a2", "a3", "after"])
        await source.loadOlder()
        XCTAssertEqual(Array(names().prefix(4)), ["d", "c1", "c2", "p3"])
    }

    /// a stranger's or a room's card waits for a tap
    func testAnyOtherCardWaitsForATap() async throws {
        let sent = try await fetchesOnCard { model in await model.activate() }
        XCTAssertTrue(sent.isEmpty)
    }

    /// the tab a swipe shows next is read ahead, and shown from that read without asking again
    func testTheNextTabIsReadAheadAndShownAtOnce() async throws {
        let (env, transport) = try await makeCard()
        let model = try card(env)
        await model.activate()
        XCTAssertEqual(model.items.count, 2)
        XCTAssertEqual(transport.calls("message", "media").map { $0.args["kind"] }, ["media", "file"], "the open tab, then its neighbour")

        model.tab = .files
        await model.loadFirstPageIfNeeded()
        XCTAssertEqual(transport.calls("message", "media").filter { $0.args["kind"] == "file" }.count, 1, "not asked again")
        XCTAssertEqual(model.items.map(\.link), [""])
        XCTAssertEqual(transport.calls("message", "media").filter { $0.args["kind"] == "media" }.count, 1, "the media tab's next is not read twice")

        model.tab = .media
        await model.loadFirstPageIfNeeded()
        XCTAssertEqual(model.items.count, 2, "the media tab's page kept")
        XCTAssertEqual(transport.calls("message", "media").filter { $0.args["kind"] == "media" }.count, 1)
    }

    private func makeCard() async throws -> (AppEnvironment, FakeTransport) {
        let transport = FakeTransport()
        let base = UUID().uuidString
        let pictures: JSONValue = .array([1, 2].map { stamp in
            let file: JSONValue = ["url": .string("https://x/\(base)-\(stamp).jpg"), "mime": "image/jpeg", "type": "image", "size": 100]
            return ["timestamp": .number(Double(stamp)), "id": .string("m\(stamp)"), "from_jid": "ann@example.org", "content": ["type": "media", "body": "", "attachments": [file]]]
        })
        let document: JSONValue = ["url": .string("https://x/\(base)-3.pdf"), "mime": "application/pdf", "type": "file", "size": 100]
        let files: JSONValue = [["timestamp": 3, "id": "m3", "from_jid": "ann@example.org", "content": ["type": "media", "body": "", "attachments": [document]]]]
        transport.answerRequests { frame in
            switch "\(frame.module) \(frame.method)" {
            case "message media_counts": ["media": 2, "file": 1]
            case "message media": frame.args["kind"] == "file" ? files : frame.args["kind"] == "media" ? pictures : .array([])
            case "http download": ["status": 404, "path": "", "size": 0, "data": ""]
            default: .null
            }
        }
        let env = AppEnvironment.makeForTesting(transport: transport)
        try await env.xmppRuntime().start()
        return (env, transport)
    }

    private func card(_ env: AppEnvironment) throws -> ContactAttachmentsViewModel {
        ContactAttachmentsViewModel(appEnv: env, owner: try BareJID("me@example.org"), peerJID: try BareJID("ann@example.org"))
    }

    private func fetchesOnCard(_ run: (ContactAttachmentsViewModel) async -> Void) async throws -> [FakeTransport.SentFrame] {
        let (env, transport) = try await makeCard()
        let model = try card(env)
        await run(model)
        try await Task.sleep(for: .milliseconds(500))
        return transport.calls("http", "download")
    }
}
