import Foundation
import XCTest
@testable import AnotherIM

/// The composer's link preview chip (anotherim-js `state/link-previews.ts`):
/// nothing fetched while typing, one fetch at Show preview, the cross sends
/// with `link_preview` 0, and only while `link_previews` is `always`.
@MainActor
final class ComposerLinkPreviewTests: XCTestCase {
    private var fetched: [String] = []

    private func makeModel(
        _ setting: TackyLinkPreviewSetting = .always,
        answer: TackyTypes.LinkMetadata? = TackyTypes.LinkMetadata(description: "", image: "", site: "Example", title: "The page", url: "https://example.org/a")
    ) -> ComposerLinkPreviews {
        ComposerLinkPreviews(setting: setting) { [weak self] url in
            self?.fetched.append(url)
            guard let answer else { throw XMPPError(.backend, "linkmeta preview: nothing to show") }
            return answer
        }
    }

    private func settle() async {
        for _ in 0 ..< 5 { await Task.yield() }
    }

    func testNothingIsOfferedUnlessPreviewsAreMadeOfOurs() {
        for setting in [TackyLinkPreviewSetting.never, .sender] {
            let model = makeModel(setting)
            XCTAssertNil(model.chip(for: "see https://example.org/a"))
            model.show(for: "see https://example.org/a")
            XCTAssertNil(model.take("see https://example.org/a"))
        }
        XCTAssertTrue(fetched.isEmpty)
        XCTAssertEqual(TackyLinkPreviewSetting(setting: ""), .sender, "unset is sender")
        XCTAssertEqual(TackyLinkPreviewSetting(setting: "always"), .always)
        XCTAssertEqual(TackyLinkPreviewSetting(setting: "sometimes"), .sender)
    }

    func testAnHttpsLinkIsOfferedAndNothingFetchedWhileTyping() {
        let model = makeModel()
        XCTAssertNil(model.chip(for: "no link here"))
        XCTAssertNil(model.chip(for: "http://example.org/a"), "only an https link is previewed")
        XCTAssertEqual(model.chip(for: "see https://www.example.org/a now"), .offer(url: "https://www.example.org/a", host: "example.org", loading: false))
        XCTAssertTrue(fetched.isEmpty)
        XCTAssertEqual(LinkPreviewRules.firstHttpsLink("http://a.org then https://b.org/x and https://c.org"), "https://b.org/x")
    }

    func testShowPreviewFetchesOnceAndTheChipShowsWhatGoes() async {
        let model = makeModel()
        let text = "see https://example.org/a"
        model.show(for: text)
        XCTAssertEqual(model.chip(for: text), .offer(url: "https://example.org/a", host: "example.org", loading: true))
        model.show(for: text)
        await settle()
        XCTAssertEqual(fetched, ["https://example.org/a"], "asked once")
        guard case .preview(let preview) = model.chip(for: text) else { return XCTFail("no preview") }
        XCTAssertEqual(preview.title, "The page")
        XCTAssertEqual(preview.site, "Example")
        // Sent: nothing said about the preview, the send attaches the one fetched; the chip goes.
        XCTAssertNil(model.take(text))
        XCTAssertEqual(model.chip(for: ""), nil)
        XCTAssertNil(model.entry)
    }

    func testAPreviewWithNothingToShowTakesTheChipAway() async {
        let model = makeModel(answer: nil)
        model.show(for: "https://example.org/a")
        await settle()
        XCTAssertNil(model.chip(for: "https://example.org/a"))
        XCTAssertEqual(model.chip(for: "https://example.org/b"), .offer(url: "https://example.org/b", host: "example.org", loading: false), "another link is offered afresh")
    }

    func testTheCrossSendsWithoutAPreviewWhileTheLinkIsStillThere() {
        let model = makeModel()
        model.dismiss(for: "see https://example.org/a")
        XCTAssertNil(model.chip(for: "see https://example.org/a"))
        XCTAssertEqual(model.take("see https://example.org/a"), false)

        model.dismiss(for: "see https://example.org/a")
        XCTAssertNil(model.take("the link went"), "the words no longer have the link: the setting decides")
        XCTAssertTrue(fetched.isEmpty)
    }

    func testTurningTheSettingOffForgetsTheChip() {
        let model = makeModel()
        model.dismiss(for: "https://example.org/a")
        model.apply(.sender)
        XCTAssertNil(model.entry)
        model.apply(.always)
        XCTAssertEqual(model.chip(for: "https://example.org/a"), .offer(url: "https://example.org/a", host: "example.org", loading: false))
    }

    func testAnotherFirstLinkForgetsWhatWasDoneAboutTheLast() {
        let model = makeModel()
        model.dismiss(for: "https://example.org/a")
        // B put before A: B is offered, and the send does not carry A's cross over to it.
        XCTAssertEqual(model.chip(for: "https://example.org/b https://example.org/a"), .offer(url: "https://example.org/b", host: "example.org", loading: false))
        XCTAssertNil(model.entry)
        XCTAssertNil(model.take("https://example.org/b https://example.org/a"))

        // A removed, deleted, and pasted again: offered again.
        model.dismiss(for: "https://example.org/a")
        model.typed("")
        XCTAssertEqual(model.chip(for: "https://example.org/a"), .offer(url: "https://example.org/a", host: "example.org", loading: false))

        // The cross holds only while A is the first link of what is sent.
        model.dismiss(for: "https://example.org/a")
        XCTAssertNil(model.take("https://example.org/b and https://example.org/a"))
    }

    func testARefusedSchedulingPutsTheCrossBackWithTheWords() async {
        let model = makeModel()
        let text = "see https://example.org/a"
        model.dismiss(for: text)
        let taken = model.entry
        XCTAssertEqual(model.take(text), false)
        model.typed("")
        // The words come back, and the cross with them.
        model.typed(text)
        model.restore(taken)
        XCTAssertNil(model.chip)
        XCTAssertEqual(model.take(text), false)

        // A fetch out when they went lost its answer: offered afresh, not stuck loading.
        let fetching = makeModel()
        fetching.show(for: text)
        let asked = fetching.entry
        XCTAssertNil(fetching.take(text))
        fetching.typed("")
        await settle()
        fetching.typed(text)
        fetching.restore(asked)
        XCTAssertEqual(fetching.chip, .offer(url: "https://example.org/a", host: "example.org", loading: false))
    }

    // MARK: - Frames

    func testTheSendAndThePreviewFrames() async throws {
        let (backend, transport) = try await makeBackend()
        let api = TackyAPI(backend: backend)
        transport.answerRequests { frame in
            switch frame.method {
            case "preview": return ["url": "https://example.org/a", "title": "A", "description": "", "site": "", "image": ""]
            case "get": return "always"
            default: return 1
            }
        }
        try await api.messageSend("me@example.org", chat: "bob@example.org", body: "https://example.org/a", linkPreview: false)
        XCTAssertEqual(transport.last("message", "send")?.args["link_preview"], 0)
        try await api.messageSend("me@example.org", chat: "bob@example.org", body: "https://example.org/a", linkPreview: nil)
        XCTAssertTrue(transport.last("message", "send")?.args["link_preview"].isNull ?? false, "left to the setting")

        let preview = try await api.linkmetaPreview("me@example.org", url: "https://example.org/a")
        XCTAssertEqual(preview.title, "A")
        XCTAssertEqual(transport.last("linkmeta", "preview")?.args, ["acc": "me@example.org", "url": "https://example.org/a"])

        let setting = await api.linkPreviewSetting()
        XCTAssertEqual(setting, .always)
        XCTAssertEqual(transport.last("setting", "get")?.args["key"], "link_previews")
    }
}

/// The draft as the chat hands it over (`typed`), then the chip's question.
private extension ComposerLinkPreviews {
    func chip(for text: String) -> Chip? {
        typed(text)
        return chip
    }

    func show(for text: String) {
        typed(text)
        show()
    }

    func dismiss(for text: String) {
        typed(text)
        dismiss()
    }
}
