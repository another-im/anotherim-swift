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
