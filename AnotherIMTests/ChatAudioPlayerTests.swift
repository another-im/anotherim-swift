@testable import AnotherIM
import XCTest

@MainActor
final class ChatAudioPlayerTests: XCTestCase {
    final class FakeEngine: ChatAudioEngine {
        var currentTime: TimeInterval = 0
        var onFinish: @MainActor () -> Void = {}
        var started: [URL] = []
        var paused = 0
        var resumed = 0

        func start(_ fileURL: URL) -> TimeInterval? {
            started.append(fileURL)
            return 3
        }

        func pause() { paused += 1 }
        func resume() { resumed += 1 }
        func stop() {}
    }

    private func sound(_ name: String, kind: String = "voice") -> JSONValue {
        ["url": .string("https://example.org/\(name)"), "kind": .string(kind), "mime": "audio/ogg", "type": "audio", "duration": 3000]
    }

    private func message(_ stamp: Int64, _ files: [JSONValue], body: String = "") -> TackyMessage {
        TackyMessage([
            "timestamp": .number(Double(stamp)),
            "content": ["type": "media", "body": .string(body), "attachments": .array(files)]
        ])
    }

    private func file(_ name: String) -> URL {
        URL(fileURLWithPath: "/tmp/\(name)")
    }

    func testTheNextSoundIsTheNewerOneSkippingOtherFiles() {
        let picture: JSONValue = ["url": "https://example.org/p.jpg", "mime": "image/jpeg", "type": "image"]
        let messages = [
            message(1, [sound("a.ogg")]),
            message(2, [picture]),
            message(3, [sound("b.mp3", kind: ""), sound("c.ogg")]),
            message(4, [], body: "words")
        ]
        XCTAssertEqual(ChatAudioPlayer.next(after: "https://example.org/a.ogg", in: messages)?.url, "https://example.org/b.mp3")
        XCTAssertEqual(ChatAudioPlayer.next(after: "https://example.org/b.mp3", in: messages)?.url, "https://example.org/c.ogg")
        XCTAssertNil(ChatAudioPlayer.next(after: "https://example.org/c.ogg", in: messages))
    }

    func testOneAtATimeAndAnEndHandsOverToTheNext() async throws {
        let engine = FakeEngine()
        let player = ChatAudioPlayer(engine: engine)
        let first = try XCTUnwrap(message(1, [sound("a.ogg")]).attachments.first)
        let second = try XCTUnwrap(message(2, [sound("b.ogg")]).attachments.first)
        player.upcoming = { $0 == first.url ? second : nil }
        player.stateOf = { [unowned self] _ in .loaded(fileURL: file("b.ogg"), previewURL: nil) }

        player.toggle(first, state: .loaded(fileURL: file("a.ogg"), previewURL: nil))
        XCTAssertEqual(player.current, first.url)
        XCTAssertTrue(player.isPlaying)

        // a tap on another stops the first and plays it
        player.toggle(second, state: .loaded(fileURL: file("b.ogg"), previewURL: nil))
        XCTAssertEqual(player.current, second.url)
        XCTAssertEqual(engine.started.map(\.lastPathComponent), ["a.ogg", "b.ogg"])

        // pause and go on
        player.toggle(second, state: .loaded(fileURL: file("b.ogg"), previewURL: nil))
        XCTAssertFalse(player.isPlaying)
        player.toggle(second, state: .loaded(fileURL: file("b.ogg"), previewURL: nil))
        XCTAssertTrue(player.isPlaying)
        XCTAssertEqual(engine.resumed, 1)

        // the first again, then its end plays the second
        player.toggle(first, state: .loaded(fileURL: file("a.ogg"), previewURL: nil))
        engine.onFinish()
        await waitUntil { await MainActor.run { player.isPlaying && player.current == second.url } }
        XCTAssertEqual(engine.started.map(\.lastPathComponent), ["a.ogg", "b.ogg", "a.ogg", "b.ogg"])

        // the last one's end stops
        engine.onFinish()
        XCTAssertNil(player.current)
        XCTAssertFalse(player.isPlaying)
    }

    func testANextSoundNotHereIsFetchedAndPlaysWhenItLands() async throws {
        let engine = FakeEngine()
        let player = ChatAudioPlayer(engine: engine)
        let first = try XCTUnwrap(message(1, [sound("a.ogg")]).attachments.first)
        let second = try XCTUnwrap(message(2, [sound("b.ogg")]).attachments.first)
        var fetched: [String] = []
        player.upcoming = { _ in second }
        player.stateOf = { [unowned self] _ in fetched.isEmpty ? .notLoaded : .loaded(fileURL: file("b.ogg"), previewURL: nil) }
        player.fetch = { fetched.append($0.url) }

        player.toggle(first, state: .loaded(fileURL: file("a.ogg"), previewURL: nil))
        engine.onFinish()
        await waitUntil { await MainActor.run { player.isPlaying } }
        XCTAssertEqual(fetched, [second.url])
        XCTAssertEqual(engine.started.last?.lastPathComponent, "b.ogg")
    }

    func testANextSoundTheAutofetchRuleRefusesIsNotWaitedFor() async throws {
        let engine = FakeEngine()
        let player = ChatAudioPlayer(engine: engine)
        let first = try XCTUnwrap(message(1, [sound("a.ogg")]).attachments.first)
        let second = try XCTUnwrap(message(2, [sound("b.ogg")]).attachments.first)
        var fetched: [String] = []
        player.upcoming = { _ in second }
        player.stateOf = { _ in .notLoaded }
        player.fetch = { fetched.append($0.url) }

        player.toggle(first, state: .loaded(fileURL: file("a.ogg"), previewURL: nil))
        engine.onFinish()
        await waitUntil { await MainActor.run { player.current == nil } }
        XCTAssertEqual(fetched, [second.url])
        XCTAssertFalse(player.isPlaying)
        XCTAssertEqual(engine.started.map(\.lastPathComponent), ["a.ogg"])
    }

    func testANextSoundAlreadyLoadingIsWaitedFor() async throws {
        let engine = FakeEngine()
        let player = ChatAudioPlayer(engine: engine)
        let first = try XCTUnwrap(message(1, [sound("a.ogg")]).attachments.first)
        let second = try XCTUnwrap(message(2, [sound("b.ogg")]).attachments.first)
        let (stream, continuation) = AsyncStream<AttachmentState>.makeStream()
        var fetched: [String] = []
        player.upcoming = { _ in second }
        player.stateOf = { _ in .loading(fraction: 0.5) }
        player.states = { _ in stream }
        player.fetch = { fetched.append($0.url) }

        player.toggle(first, state: .loaded(fileURL: file("a.ogg"), previewURL: nil))
        engine.onFinish()
        await waitUntil { await MainActor.run { fetched == [second.url] } }
        XCTAssertEqual(player.current, second.url)
        XCTAssertFalse(player.isPlaying)
        continuation.yield(.loaded(fileURL: file("b.ogg"), previewURL: nil))
        await waitUntil { await MainActor.run { player.isPlaying } }
        XCTAssertEqual(engine.started.last?.lastPathComponent, "b.ogg")
    }
}
