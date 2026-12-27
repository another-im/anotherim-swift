import XCTest
@testable import AnotherIM

/// apps in chats: the limits, the names, the cards and what goes out, over a `FakeTransport`
@MainActor
final class WebxdcTests: XCTestCase {
    private func message(_ args: [String: JSONValue]) -> TackyMessage {
        TackyMessage(.object(args))
    }

    func testAnAppIsAFileWithAThread() {
        let content: JSONValue = ["type": "media", "attachments": [["url": "https://example.org/quiz.xdc", "name": "quiz.xdc", "mime": "application/zip"]]]
        let app = message(["id": "m1", "timestamp": 7, "thread": "t1", "content": content])
        XCTAssertTrue(WebxdcRules.isApp(app.attachments[0], in: app))
        let file = message(["id": "m1", "timestamp": 7, "content": content])
        XCTAssertFalse(WebxdcRules.isApp(file.attachments[0], in: file))
        let locked: JSONValue = ["type": "media", "attachments": [["url": "", "name": "quiz.xdc", "unreadable": "cipher"]]]
        let sealed = message(["id": "m1", "timestamp": 7, "thread": "t1", "content": locked])
        XCTAssertFalse(WebxdcRules.isApp(sealed.attachments[0], in: sealed))
        XCTAssertTrue(WebxdcRules.isFile(mime: "application/webxdc+zip", name: "a"))
        XCTAssertFalse(WebxdcRules.isFile(mime: "application/zip", name: "a.zip"))
    }

    /// the same name anotherim-js gives: the first 32 digits of sha-256 of "ann@example.org|room@example.org|t1"
    func testAnInstanceIsOneChatsOneAccountsOneApps() {
        let instance = WebxdcRules.instance(account: "ann@example.org", chat: "room@example.org?join", app: "t1")
        XCTAssertEqual(instance, "c020b8b8351ec20afd2b9d9a459ec350")
        XCTAssertEqual(instance, WebxdcRules.instance(account: "ann@example.org", chat: "room@example.org", app: "t1"))
        XCTAssertNotEqual(instance, WebxdcRules.instance(account: "bob@example.org", chat: "room@example.org", app: "t1"))
        XCTAssertNotEqual(instance, WebxdcRules.instance(account: "ann@example.org", chat: "room@example.org", app: "t2"))
        XCTAssertEqual(WebxdcRules.storeID(instance)?.uuidString.replacingOccurrences(of: "-", with: "").lowercased(), instance)
        XCTAssertNil(WebxdcRules.storeID("ab"))
    }

    func testTheBucket() {
        let start = ContinuousClock.now
        var bucket = WebxdcBucket(now: start)
        XCTAssertEqual((0 ..< 30).count { _ in bucket.take(now: start) }, 20)
        XCTAssertFalse(bucket.take(now: start + .milliseconds(900)))
        XCTAssertTrue(bucket.take(now: start + .milliseconds(2_000)))
        XCTAssertEqual((0 ..< 60).count { _ in bucket.take(now: start + .seconds(500)) }, 20)
    }

    func testAnUpdateIsCut() {
        XCTAssertNil(WebxdcOutgoing(["payload": String(repeating: "é", count: 64_001)]))
        XCTAssertNil(WebxdcOutgoing(["info": "x"]))
        let update = WebxdcOutgoing([
            "payload": "1", "info": String(repeating: "a", count: 2_000), "document": String(repeating: "b", count: 300),
            "summary": String(repeating: "c", count: 600)
        ])
        XCTAssertEqual(update?.info.count, 1_000)
        XCTAssertEqual(update?.document.count, 200)
        XCTAssertEqual(update?.summary.count, 500)
    }

    func testLinks() {
        XCTAssertNotNil(WebxdcRules.link("https://example.org/a?b=c"))
        XCTAssertNotNil(WebxdcRules.link("mailto:ann@example.org"))
        XCTAssertNotNil(WebxdcRules.link("xmpp:ann@example.org"))
        for refused in ["javascript:alert(1)", "file:///etc/passwd", "tel:123", "https:", "webxdc://x.localhost/", "data:text/html,a"] {
            XCTAssertNil(WebxdcRules.link(refused), refused)
        }
        let words = WebxdcRules.linkQuestion(URL(string: "https://example.org/a?b=c") ?? URL(fileURLWithPath: "/"))
        XCTAssertEqual(words, "This opens https://example.org/a?b=c on example.org, an external website. It may compromise your privacy.")
    }

    func testFileNamesAndRanges() throws {
        func name(_ text: String) throws -> String? { WebxdcFiles.name(try XCTUnwrap(URL(string: text))) }
        XCTAssertEqual(try name("webxdc://a.localhost/"), "index.html")
        XCTAssertEqual(try name("webxdc://a.localhost/img/a%20b.png?x=1#y"), "img/a b.png")
        XCTAssertNil(try name("webxdc://a.localhost/x/%2e%2e/%2e%2e/secret"))
        XCTAssertEqual(WebxdcFiles.range("bytes=0-1", size: 10), 0 ..< 2)
        XCTAssertEqual(WebxdcFiles.range("bytes=4-", size: 10), 4 ..< 10)
        XCTAssertEqual(WebxdcFiles.range("bytes=-3", size: 10), 7 ..< 10)
        XCTAssertEqual(WebxdcFiles.range("bytes=8-99", size: 10), 8 ..< 10)
        for whole in [nil, "bytes=10-", "bytes=5-2", "bytes=0-1,4-5", "items=0-1", "bytes=-0"] {
            XCTAssertNil(WebxdcFiles.range(whole, size: 10), whole ?? "none")
        }
    }

    func testRefusals() {
        func refusal(_ words: String) -> WebxdcRefusal? { WebxdcRefusal(TackyError.backend(words)) }
        XCTAssertEqual(refusal("webxdc describe: no app: t1"), .noApp)
        XCTAssertEqual(refusal("webxdc describe: not downloaded: t1"), .notDownloaded)
        XCTAssertEqual(refusal("webxdc file: not loaded: t1"), .notLoaded)
        XCTAssertEqual(refusal("webxdc send_update: ann@example.org is end-to-end encrypted, and an app's data would go in the clear"), .encrypted)
        XCTAssertNil(refusal("something else"))
    }

    func testAPickedAppKeepsItsType() {
        let picked = PickedAttachment.data(Data([0x50, 0x4B, 3, 4]), name: "Quiz.xdc")
        XCTAssertEqual(picked.mime, WebxdcRules.mime)
        XCTAssertEqual(picked.name, "Quiz.xdc")
        XCTAssertTrue(picked.isWebxdc)
        XCTAssertFalse(PickedAttachment.data(Data([0x50, 0x4B, 3, 4]), name: "a.zip").isWebxdc)
    }

    // MARK: - Cards

    private func place(_ app: WebxdcFakeApp) throws -> WebxdcPlace {
        try XCTUnwrap(WebxdcPlace(message: app.message, account: app.account, chat: app.chat))
    }

    func testTheFileIsHandedOverOnlyForTheApp() async throws {
        let (backend, transport) = try await makeBackend()
        let app = WebxdcFakeApp()
        app.updates = [["serial": 1, "info": "Ann began"], ["serial": 2, "summary": "3 votes"]]
        app.serve(transport)
        let host = WebxdcHost(api: { TackyAPI(backend: backend) }, defaults: try fresh())
        let card = host.card(try place(app))
        await host.read(card, path: nil)
        XCTAssertEqual(card.state, .away)
        await host.read(card, path: "/quiz.xdc")
        XCTAssertEqual(card.state, .ready)
        XCTAssertEqual(card.name, "Quiz")
        XCTAssertEqual(card.lines, ["3 votes", "Ann began"])

        // a long history is not read again for its last line
        app.updates = (1 ... 100).map { ["serial": .number(Double($0)), "info": .string("n\($0)")] }
        app.maxSerial = 100
        let long = host.card(try place(WebxdcFakeApp(thread: "t2")))
        await host.read(long, path: "/quiz.xdc")
        XCTAssertEqual(long.lines, ["n100"])
        XCTAssertEqual(transport.sent.last { $0.method == "updates" }?.args["since"].intValue, 80)

        app.refusal = "webxdc describe: no app: t1"
        await host.read(card, path: "/quiz.xdc")
        XCTAssertEqual(card.state, WebxdcCard.State.none)
        XCTAssertEqual(transport.sent.last?.args["path"], .null)
    }

    func testAnAppWithoutAPageOrTooLargeIsNotOpened() async throws {
        let (backend, transport) = try await makeBackend()
        let app = WebxdcFakeApp(files: ["a.js": "1"])
        app.serve(transport)
        let host = WebxdcHost(api: { TackyAPI(backend: backend) }, defaults: try fresh())
        let card = host.card(try place(app))
        for size in [1, WebxdcRules.maxAppBytes + 1] {
            app.size = size
            do {
                _ = try await host.open(card, path: "/quiz.xdc", sender: "", doors: WebxdcDoors())
                XCTFail("opened")
            } catch {}
            XCTAssertNil(host.running)
            XCTAssertFalse(card.isOpening)
        }
    }

    /// before the room lets us in libtacky names us by our nick there, after it by our occupant id
    func testAnAppInARoomWaitsForTheJoin() async throws {
        let (backend, transport) = try await makeBackend()
        let app = WebxdcFakeApp(thread: "room-\(UUID().uuidString)")
        app.selfAddresses = ["xmpp:soup@rooms.example.org/ann", "xmpp:soup@rooms.example.org/ann", "occupant-1"]
        app.serve(transport)
        let room = try XCTUnwrap(WebxdcPlace(message: app.message, account: app.account, chat: "soup@rooms.example.org?join"))
        XCTAssertEqual(room.room, "soup@rooms.example.org")
        XCTAssertNil(try place(app).room)
        let host = WebxdcHost(api: { TackyAPI(backend: backend) }, defaults: try fresh(), joinPatience: .seconds(5))
        let runner = try await host.open(host.card(room), path: "/quiz.xdc", sender: "", doors: WebxdcDoors())
        XCTAssertEqual(runner?.app.selfAddr, "occupant-1")
        host.closeAll()

        // never let in: not opened under another name
        app.selfAddresses = ["xmpp:soup@rooms.example.org/ann"]
        let hasty = WebxdcHost(api: { TackyAPI(backend: backend) }, defaults: try fresh(), joinPatience: .zero)
        do {
            _ = try await hasty.open(hasty.card(room), path: "/quiz.xdc", sender: "", doors: WebxdcDoors())
            XCTFail("opened")
        } catch {}

        // in, and the room has no occupant ids
        app.isJoined = true
        let nameless = try await hasty.open(hasty.card(room), path: "/quiz.xdc", sender: "", doors: WebxdcDoors())
        XCTAssertEqual(nameless?.app.selfAddr, "xmpp:soup@rooms.example.org/ann")
        hasty.closeAll()
    }

    /// libtacky keeps the stamp our message had when the file was handed over, and the server's one comes after
    func testAnAppOfOursOpensAfterItsMessageMoved() async throws {
        let (backend, transport) = try await makeBackend()
        let app = WebxdcFakeApp(thread: "moved-\(UUID().uuidString)")
        app.hasMoved = true
        app.serve(transport)
        let host = WebxdcHost(api: { TackyAPI(backend: backend) }, defaults: try fresh())
        let card = host.card(try place(app))
        let opened = try await host.open(card, path: "/quiz.xdc", sender: "", doors: WebxdcDoors())
        XCTAssertNotNil(opened)
        XCTAssertFalse(app.hasMoved)
        host.closeAll()

        // its first page cannot be read: said, not shown blank
        app.unreadable = true
        do {
            _ = try await host.open(card, path: "/quiz.xdc", sender: "", doors: WebxdcDoors())
            XCTFail("opened")
        } catch {}
    }

    func testWhatEndsARunningApp() async throws {
        let (backend, transport) = try await makeBackend()
        let app = WebxdcFakeApp(thread: "ends-\(UUID().uuidString)")
        app.serve(transport)
        let host = WebxdcHost(api: { TackyAPI(backend: backend) }, defaults: try fresh())
        let card = host.card(try place(app))
        func event(_ module: String, _ name: String, _ args: [String: JSONValue]) -> XMPPEvent {
            XMPPEvent(TackyEvent(module: module, name: name, args: .object(args.merging(["acc": .string(app.account)]) { old, _ in old })))
        }
        let harmless = [
            event("message", "Retracted", ["jid": .string(app.chat), "id": "m2", "timestamp": 7]),
            event("message", "Retracted", ["jid": "eve@example.org", "id": "m1", "timestamp": 7]),
            event("omemo", "Enabled", ["jid": .string(app.chat), "value": false]),
            event("account", "Removed", ["acc": "eve@example.org"])
        ]
        let ending = [
            event("message", "Retracted", ["jid": .string(app.chat), "id": "m1", "timestamp": 8]),
            event("omemo", "Enabled", ["jid": .string(app.chat), "value": true]),
            event("storage", "Locked", [:]),
            event("account", "Removed", [:])
        ]
        for last in ending {
            let opened = try await host.open(card, path: "/quiz.xdc", sender: "", doors: WebxdcDoors())
            let runner = try XCTUnwrap(opened)
            for event in harmless { host.handle(event) }
            XCTAssertFalse(runner.hasEnded, "\(last.kind)")
            XCTAssertTrue(WebxdcHost.wants(last))
            host.handle(last)
            XCTAssertTrue(runner.hasEnded, "\(last.kind)")
        }
        // the account is gone, and what its apps kept with it
        for _ in 0 ..< 800 where !host.leaving.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(host.leaving, [])
    }

    /// from the wire to the host: an event the environment does not let through never gets there
    func testTheEnvironmentPassesItsEventsOn() async throws {
        let transport = FakeTransport()
        let app = WebxdcFakeApp(thread: "env-\(UUID().uuidString)")
        app.serve(transport)
        let env = AppEnvironment.makeForTesting(transport: transport)
        await env.bootstrap()
        let card = env.webxdc.card(try place(app))
        await env.webxdc.read(card, path: "/quiz.xdc")
        XCTAssertEqual(card.lines, [])
        app.updates = [["serial": 1, "summary": "3 votes"]]
        transport.emit("webxdc", "Update", ["acc": .string(app.account), "jid": .string(app.chat), "app_id": .string(app.thread), "serial": 1])
        for _ in 0 ..< 300 where card.lines.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(card.lines, ["3 votes"])

        let opened = try await env.webxdc.open(card, path: "/quiz.xdc", sender: "", doors: WebxdcDoors())
        let runner = try XCTUnwrap(opened)
        transport.emit("message", "Retracted", ["acc": .string(app.account), "jid": .string(app.chat), "id": "m1", "timestamp": 8])
        for _ in 0 ..< 300 where !runner.hasEnded { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(runner.hasEnded)
        env.webxdc.forget(account: app.account)
        for _ in 0 ..< 800 where !env.webxdc.leaving.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(env.webxdc.leaving, [])
    }

    private func fresh() throws -> UserDefaults {
        let name = "webxdc.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        addTeardownBlock { UserDefaults.standard.removePersistentDomain(forName: name) }
        return defaults
    }
}

/// an app as libtacky answers for one, its files in memory
final class WebxdcFakeApp: @unchecked Sendable {
    let account = "ann@example.org"
    let chat = "bob@example.org"
    let thread: String
    var files: [String: String]
    var updates: [[String: JSONValue]] = []
    var refusal = ""
    var size = 0
    var maxSerial = 2
    /// described from what is held, but no file read until the file is handed over again
    var hasMoved = false
    var unreadable = false
    /// one a describe, the last for good
    var selfAddresses = ["ann@example.org"]
    var isJoined = false

    init(files: [String: String] = ["index.html": "<p>hi"], thread: String = "t1") {
        self.files = files
        self.thread = thread
    }

    var message: TackyMessage {
        TackyMessage(["id": "m1", "timestamp": 7, "thread": .string(thread), "is_outgoing": true, "content": ["type": "media", "attachments": []]])
    }

    func serve(_ transport: FakeTransport) {
        transport.onSend = { [weak self, weak transport] frame in
            guard let self, let transport, let token = frame.token else { return }
            if frame.module == "muc", frame.method == "is_joined" { return transport.answer(token, .bool(isJoined)) }
            guard frame.module == "webxdc" else { return transport.answer(token, false) }
            switch frame.method {
            case "describe":
                if !refusal.isEmpty { return transport.fail(token, refusal) }
                if !frame.args["path"].isNull { hasMoved = false }
                if frame.args["path"].isNull, !hasMoved { return transport.fail(token, "webxdc describe: not downloaded: t1") }
                let address = selfAddresses.count > 1 ? selfAddresses.removeFirst() : selfAddresses[0]
                transport.answer(token, [
                    "app_id": .string(thread), "name": "Quiz", "self_addr": .string(address), "self_name": "Ann", "max_serial": .number(Double(maxSerial)),
                    "files": .array(files.map { ["name": .string($0.key), "size": .number(Double(max(size, $0.value.utf8.count)))] })
                ])

            case "file":
                if hasMoved { return transport.fail(token, "webxdc file: no app: that message is not the app of instance t1") }
                guard !unreadable, let text = files[frame.args["name"].stringValue] else { return transport.fail(token, "webxdc file: no file") }
                transport.answer(token, .string(Data(text.utf8).base64EncodedString()))

            case "updates":
                let since = frame.args["since"].intValue
                transport.answer(token, .array(updates.filter { ($0["serial"]?.intValue ?? 0) > since }.map { .object($0) }))

            default:
                transport.answer(token, "ok")
            }
        }
    }
}
