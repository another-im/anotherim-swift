import SwiftUI
import XCTest
@testable import AnotherIM

/// A chat's media at the foot of a card (item 18): what its first show holds.
@MainActor
final class ContactMediaTests: XCTestCase {
    private func row(_ stamp: Int64) -> JSONValue {
        let file: JSONValue = ["url": .string("https://x/\(stamp).jpg"), "mime": "image/jpeg", "type": "image"]
        return ["timestamp": .number(Double(stamp)), "id": .string("m\(stamp)"), "from_jid": "ann@example.org", "content": ["type": "media", "body": "", "attachments": [file]]]
    }

    /// the counts come first and the tabs with them; the page asked for then must still land
    func testTheFirstPageShowsOnceTheCountsBringTheTabs() async throws {
        let transport = FakeTransport()
        let rows: JSONValue = [row(3), row(2), row(1)]
        transport.answerRequests { [weak transport] frame in
            switch "\(frame.module) \(frame.method)" {
            case "message media_counts":
                return ["media": 3]

            case "message media":
                // late enough for the form to have drawn the tabs
                if let token = frame.token {
                    DispatchQueue.global().asyncAfter(deadline: .now() + 0.3) { transport?.answer(token, rows) }
                }
                return nil

            default:
                return .null
            }
        }
        let env = AppEnvironment.makeForTesting(transport: transport)
        try await env.xmppRuntime().start()
        let model = ContactAttachmentsViewModel(appEnv: env, owner: try BareJID("me@example.org"), peerJID: try BareJID("ann@example.org"))
        let window = ChatListFixture.host(env, style: .light, size: CGSize(width: 393, height: 852)) {
            Form {
                Section { Text(verbatim: "card") }
                ContactMediaSection(viewModel: model, shown: .constant(ContactMediaShown()))
            }
        }
        defer { window.isHidden = true }
        await waitUntil { await MainActor.run { model.counts["media"] == 3 } }
        await waitUntil { await MainActor.run { model.items.count == 3 } }
        XCTAssertNil(model.errorMessage)
    }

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

    /// a stranger's or a room's card waits for a tap
    func testAnyOtherCardWaitsForATap() async throws {
        let sent = try await fetchesOnCard { model in await model.activate() }
        XCTAssertTrue(sent.isEmpty)
    }

    private func fetchesOnCard(_ run: (ContactAttachmentsViewModel) async -> Void) async throws -> [FakeTransport.SentFrame] {
        let transport = FakeTransport()
        let base = UUID().uuidString
        let rows: JSONValue = .array([1, 2].map { stamp in
            let file: JSONValue = ["url": .string("https://x/\(base)-\(stamp).jpg"), "mime": "image/jpeg", "type": "image", "size": 100]
            return ["timestamp": .number(Double(stamp)), "id": .string("m\(stamp)"), "from_jid": "ann@example.org", "content": ["type": "media", "body": "", "attachments": [file]]]
        })
        transport.answerRequests { frame in
            switch "\(frame.module) \(frame.method)" {
            case "message media_counts": ["media": 2]
            case "message media": rows
            case "http download": ["status": 404, "path": "", "size": 0, "data": ""]
            default: .null
            }
        }
        let env = AppEnvironment.makeForTesting(transport: transport)
        try await env.xmppRuntime().start()
        let model = ContactAttachmentsViewModel(appEnv: env, owner: try BareJID("me@example.org"), peerJID: try BareJID("ann@example.org"))
        await run(model)
        try await Task.sleep(for: .milliseconds(500))
        return transport.calls("http", "download")
    }

    /// the viewer asked for from the card's media stays open: presented once, from the form
    func testAPictureOpenedFromTheCardStaysOpen() async throws {
        let transport = FakeTransport()
        let rows: JSONValue = [row(3), row(2), row(1)]
        transport.answerRequests { frame in
            switch "\(frame.module) \(frame.method)" {
            case "message media_counts": ["media": 3]
            case "message media": rows
            default: .null
            }
        }
        let env = AppEnvironment.makeForTesting(transport: transport)
        try await env.xmppRuntime().start()
        let owner = try BareJID("me@example.org")
        let model = ContactAttachmentsViewModel(appEnv: env, owner: owner, peerJID: try BareJID("ann@example.org"))
        let card = Card(model: model)
        let window = ChatListFixture.host(env, style: .light, size: CGSize(width: 393, height: 852)) { CardForm(card: card) }
        defer { window.isHidden = true }
        await waitUntil { await MainActor.run { model.items.count == 3 } }
        try await Task.sleep(for: .milliseconds(300))

        let message = TackyMessage(row(1))
        let opened = PhotoViewerItem(message: message, attachment: message.attachments[0])
        card.shown.photos = ChatPhotoViewerRequest(
            source: PhotoViewerSource(opened: opened, api: try env.api(), owner: owner, chat: "ann@example.org"),
            openedID: opened.id,
            load: { _, _ in nil }
        )
        await waitUntil { await MainActor.run { window.rootViewController?.presentedViewController != nil } }
        try await Task.sleep(for: .seconds(2))
        XCTAssertNotNil(card.shown.photos, "nothing closed the viewer")
        XCTAssertNotNil(window.rootViewController?.presentedViewController)
        card.shown.photos = nil
        await waitUntil { await MainActor.run { window.rootViewController?.presentedViewController == nil } }
    }
}

@MainActor
private final class Card: ObservableObject {
    @Published var shown = ContactMediaShown()
    let model: ContactAttachmentsViewModel

    init(model: ContactAttachmentsViewModel) {
        self.model = model
    }
}

private struct CardForm: View {
    @ObservedObject var card: Card

    var body: some View {
        Form {
            Section { Text(verbatim: "card") }
            ContactMediaSection(viewModel: card.model, shown: $card.shown)
        }
        .contactMediaCovers($card.shown)
    }
}
