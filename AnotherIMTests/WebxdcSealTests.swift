import Network
import WebKit
import XCTest
@testable import AnotherIM

/// an app in its real web view against a server on this machine that counts who comes: the app must not reach it by any
/// way a page has, and must keep what the spec promises it
@MainActor
final class WebxdcSealTests: XCTestCase {
    private struct Running {
        let runner: WebxdcRunner
        let webView: WKWebView
        let transport: FakeTransport
    }

    private var runners: [WebxdcRunner] = []
    private var windows: [UIWindow] = []

    override func tearDown() async throws {
        let instances = runners.map(\.place.instance)
        runners.forEach { $0.stop() }
        runners = []
        windows = []
        for instance in Set(instances) { _ = await WebxdcSeal.removeStorage(instance) }
    }

    private static let page = "<!doctype html><meta charset=utf-8><title>one</title><script src=webxdc.js></script><script src=app.js></script><body>"

    private func run(_ app: WebxdcFakeApp, doors: WebxdcDoors = WebxdcDoors()) async throws -> Running {
        let (backend, transport) = try await makeBackend()
        app.serve(transport)
        let api = TackyAPI(backend: backend)
        let place = try XCTUnwrap(WebxdcPlace(message: app.message, account: app.account, chat: app.chat))
        let described = try await api.webxdcDescribe(app.account, chat: app.chat, app: app.thread, id: "m1", path: "/quiz.xdc")
        let runner = WebxdcRunner(place: place, app: described, path: "/quiz.xdc", api: api, doors: doors)
        runners.append(runner)
        try await runner.start()
        let webView = try XCTUnwrap(runner.webView)
        show(webView)
        try await loaded(webView, "one")
        return Running(runner: runner, webView: webView, transport: transport)
    }

    private func show(_ webView: WKWebView) {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 300, height: 300))
        window.addSubview(webView)
        webView.frame = window.bounds
        window.isHidden = false
        windows.append(window)
    }

    private func loaded(_ webView: WKWebView, _ title: String) async throws {
        for _ in 0 ..< 1_500 {
            if webView.title == title, !webView.isLoading { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("\(title) did not load")
    }

    private func ask(_ webView: WKWebView, _ script: String, _ arguments: [String: Any] = [:]) async throws -> String {
        try await webView.callAsyncJavaScript(script, arguments: arguments, in: nil, contentWorld: .page) as? String ?? ""
    }

    private func until(_ what: String, _ condition: () -> Bool) async throws {
        for _ in 0 ..< 1_000 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTFail(what)
    }

    /// every way out a page has; each says how it ended
    private static let waysOut = """
    const at = "http://127.0.0.1:" + port, ws = "ws://127.0.0.1:" + port, out = [];
    const within = (p) => Promise.race([p, new Promise((r) => setTimeout(() => r("no answer"), 1500))]);
    const load = (tag, set) => within(new Promise((r) => {
        const e = document.createElement(tag); e.onload = () => r("in"); e.onerror = () => r("refused"); set(e); document.body.append(e);
    }));
    const say = async (name, p) => { let v; try { v = await p(); } catch (e) { v = "refused"; } out.push(name + "=" + v); };
    await say("fetch", () => within(fetch(at + "/fetch", { mode: "no-cors" }).then(() => "in")));
    await say("xhr", () => within(new Promise((r) => {
        const x = new XMLHttpRequest(); x.onload = () => r("in"); x.onerror = () => r("refused"); x.open("GET", at + "/xhr"); x.send(); })));
    await say("socket", () => within(new Promise((r) => { const s = new WebSocket(ws + "/ws"); s.onopen = () => r("in"); s.onerror = () => r("refused"); s.onclose = () => r("refused"); })));
    await say("events", () => within(new Promise((r) => { const s = new EventSource(at + "/es"); s.onopen = () => r("in"); s.onerror = () => { s.close(); r("refused"); }; })));
    await say("beacon", async () => (navigator.sendBeacon(at + "/beacon", "x"), "tried"));
    await say("image", () => load("img", (e) => { e.src = at + "/i.png"; }));
    await say("script", () => load("script", (e) => { e.src = at + "/s.js"; }));
    await say("style", () => load("link", (e) => { e.rel = "stylesheet"; e.href = at + "/s.css"; }));
    await say("preconnect", async () => { for (const rel of ["preconnect", "prefetch", "preload", "dns-prefetch"]) { const e = document.createElement("link"); e.rel = rel; e.as = "image"; e.href = at + "/" + rel; document.head.append(e); } return "tried"; });
    await say("video", () => within(new Promise((r) => { const e = document.createElement("video"); e.onloadeddata = () => r("in"); e.onerror = () => r("refused"); e.src = at + "/v.mp4"; document.body.append(e); e.load(); })));
    await say("font", () => within(new FontFace("x", "url(" + at + "/f.woff)").load().then(() => "in")));
    await say("frame", async () => { const e = document.createElement("iframe"); e.src = at + "/frame"; document.body.append(e); return "tried"; });
    await say("form", async () => { const f = document.createElement("form"); f.method = "post"; f.action = at + "/form"; document.body.append(f); f.submit(); return "tried"; });
    await say("worker", () => within(new Promise((r) => {
        const w = new Worker(URL.createObjectURL(new Blob(["fetch('" + at + "/w',{mode:'no-cors'}).then(()=>postMessage('in'),()=>postMessage('refused'))"]))); w.onmessage = (e) => r(e.data); w.onerror = () => r("refused"); })));
    await new Promise((r) => setTimeout(r, 500));
    return out.join(" ");
    """

    func testNothingGetsOut() async throws {
        let server = try CountingServer()
        let port = try await server.start()
        defer { server.stop() }

        // the same page unsealed does reach the server: the ways out are real
        let open = WKWebView(frame: .zero)
        show(open)
        open.loadHTMLString("<!doctype html><title>open</title><body>", baseURL: URL(string: "http://127.0.0.1:\(port)/"))
        try await loaded(open, "open")
        let free = try await ask(open, Self.waysOut.replacingOccurrences(of: "f.submit();", with: ""), ["port": port])
        let reached = server.count
        print("WEBXDC open: \(free); connections \(reached)")
        XCTAssertGreaterThan(reached, 0)
        XCTAssertTrue(free.contains("fetch=in"), free)
        open.stopLoading()
        open.loadHTMLString("", baseURL: nil)
        try await Task.sleep(for: .milliseconds(500))

        let webView = try await run(WebxdcFakeApp(files: ["index.html": Self.page, "app.js": ""])).webView
        server.reset()
        let sealed = try await ask(webView, Self.waysOut, ["port": port])
        print("WEBXDC sealed: \(sealed); connections \(server.count)")
        XCTAssertFalse(sealed.contains("=in"), sealed)
        // then the page itself tries to leave
        _ = try? await ask(webView, "location.href = 'http://127.0.0.1:' + port + '/away?secret'; return ''", ["port": port])
        try await Task.sleep(for: .seconds(1))
        XCTAssertEqual(webView.url?.scheme, "webxdc")
        XCTAssertEqual(server.count, 0)
    }

    /// a page served without the policy is held by the rest
    func testHeldWithoutThePolicyToo() async throws {
        let server = try CountingServer()
        let port = try await server.start()
        defer { server.stop() }
        let instance = WebxdcRules.instance(account: "ann@example.org", chat: "bob@example.org", app: UUID().uuidString)
        let files = WebxdcFiles(instance: instance) { _ in throw XMPPError.notRunning }
        let webView = WKWebView(frame: .zero, configuration: try await WebxdcSeal.configuration(instance: instance, files: files))
        show(webView)
        webView.loadHTMLString("<!doctype html><title>bare</title><body>", baseURL: WebxdcSeal.root(instance))
        try await loaded(webView, "bare")
        let said = try await ask(webView, Self.waysOut.replacingOccurrences(of: "f.submit();", with: ""), ["port": port])
        print("WEBXDC no policy: \(said); connections \(server.count)")
        XCTAssertFalse(said.contains("=in"), said)
        XCTAssertEqual(server.count, 0)
    }

    func testNoCallsEvenInAFrameMadeOnTheSpot() async throws {
        let webView = try await run(WebxdcFakeApp(files: ["index.html": Self.page, "app.js": ""])).webView
        let said = try await ask(webView, """
        const f = document.createElement("iframe"); document.body.append(f);
        const g = document.createElement("iframe"); g.srcdoc = "<p>"; document.body.append(g);
        const early = typeof f.contentWindow.RTCPeerConnection;
        await new Promise((r) => setTimeout(r, 300));
        return [typeof RTCPeerConnection, typeof webkitRTCPeerConnection, early, typeof g.contentWindow.RTCPeerConnection, typeof navigator.mediaDevices,
        "secure=" + isSecureContext, "subtle=" + !!(window.crypto && crypto.subtle), "open=" + window.open("https://example.org/")].join(" ");
        """)
        print("WEBXDC calls: \(said)")
        XCTAssertTrue(said.hasPrefix("undefined undefined undefined undefined undefined"), said)
    }

    func testStorageIsTheInstancesOwnAndASecondPageOpens() async throws {
        let files = ["index.html": Self.page, "app.js": "", "two.html": "<!doctype html><title>two</title><script src=webxdc.js></script><a href=index.html>back</a>"]
        let write = """
        localStorage.setItem("k", v);
        const db = await new Promise((r, j) => { const q = indexedDB.open("d", 1); q.onupgradeneeded = () => q.result.createObjectStore("s"); q.onsuccess = () => r(q.result);
            q.onerror = () => j(q.error); });
        await new Promise((r, j) => { const t = db.transaction("s", "readwrite"); t.objectStore("s").put(v, "k"); t.oncomplete = r; t.onerror = () => j(t.error); });
        db.close(); return "";
        """
        let read = """
        const db = await new Promise((r, j) => { const q = indexedDB.open("d", 1); q.onupgradeneeded = () => q.result.createObjectStore("s"); q.onsuccess = () => r(q.result);
            q.onerror = () => j(q.error); });
        const v = await new Promise((r) => { const q = db.transaction("s").objectStore("s").get("k"); q.onsuccess = () => r(q.result); });
        db.close(); return localStorage.getItem("k") + " " + v;
        """
        let first = WebxdcFakeApp(files: files, thread: "store-1-\(UUID().uuidString)")
        let running = try await run(first)
        let webView = running.webView
        _ = try await ask(webView, write, ["v": "mine"])
        _ = try await ask(webView, "location.href = 'two.html'; return ''")
        try await loaded(webView, "two")
        let second = try await ask(webView, "return webxdc.selfName + ' '") + (try await ask(webView, read))
        XCTAssertEqual(second, "Ann mine mine")

        let other = try await run(WebxdcFakeApp(files: files, thread: "store-2-\(UUID().uuidString)")).webView
        let elsewhere = try await ask(other, read)
        XCTAssertEqual(elsewhere, "null undefined")

        // closed and opened again it finds what it kept
        try await Task.sleep(for: .seconds(1))
        running.runner.stop()
        let again = try await run(first).webView
        let kept = try await ask(again, read)
        XCTAssertEqual(kept, "mine mine")
    }

    func testUpdatesGoBothWaysInOrder() async throws {
        let app = WebxdcFakeApp(files: ["index.html": Self.page, "app.js": "window.got = [];"])
        app.updates = [["serial": 2, "payload": "{\"n\":2}", "info": "two"], ["serial": 1, "payload": "{\"n\":1}"]]
        let runnerApp = try await run(app)
        let runner = runnerApp.runner
        let webView = runnerApp.webView
        let transport = runnerApp.transport
        let backlog = try await ask(webView, """
        await webxdc.setUpdateListener((u) => got.push(u.payload.n + "/" + u.serial + "/" + u.max_serial + "/" + (u.info || "")), 0);
        return got.join(" ");
        """)
        XCTAssertEqual(backlog, "1/1/2/ 2/2/2/two")
        app.updates.append(["serial": 3, "payload": "{\"n\":3}"])
        runner.pump()
        let after = try await ask(webView, "for (let i = 0; i < 200 && got.length < 3; i++) await new Promise((r) => setTimeout(r, 10)); return got.join(' ')")
        XCTAssertEqual(after, "1/1/2/ 2/2/2/two 3/3/3/")

        let props = try await ask(webView, """
        let large = "sent"; try { webxdc.sendUpdate({ payload: "x".repeat(128000) }); } catch (e) { large = "refused"; }
        for (let i = 0; i < 25; i++) webxdc.sendUpdate({ payload: { i }, info: "i" + i, summary: "s" });
        return [webxdc.selfAddr, webxdc.isAppSender, webxdc.isBroadcast, webxdc.sendUpdateInterval, webxdc.sendUpdateMaxSize, large].join(" ");
        """)
        XCTAssertEqual(props, "ann@example.org true false 10000 128000 refused")
        try await until("the updates") { transport.sent.filter { $0.method == "send_update" }.count >= 20 }
        try await Task.sleep(for: .milliseconds(200))
        let sent = transport.sent.filter { $0.method == "send_update" }
        XCTAssertEqual(sent.map { $0.args["payload"].stringValue }, (0 ..< 20).map { "{\"i\":\($0)}" })
        XCTAssertEqual(sent.first?.args["info"].stringValue, "i0")
    }

    func testRealtimeOnlyWhileJoined() async throws {
        let runnerApp = try await run(WebxdcFakeApp(files: ["index.html": Self.page, "app.js": "window.got = [];"]))
        let runner = runnerApp.runner
        let webView = runnerApp.webView
        let transport = runnerApp.transport
        runner.hear(Data([9]))
        let joined = try await ask(webView, """
        window.ch = webxdc.joinRealtimeChannel(); ch.setListener((d) => got.push(d.constructor.name + ":" + d.join(",")));
        let twice = "joined"; try { webxdc.joinRealtimeChannel(); } catch (e) { twice = "refused"; }
        ch.send(new Uint8Array([1, 2, 255])); return twice;
        """)
        XCTAssertEqual(joined, "refused")
        try await until("the data") { transport.sent.contains { $0.method == "send_realtime" } }
        XCTAssertEqual(transport.sent.last { $0.method == "send_realtime" }?.args["data"].stringValue, "AQL/")
        runner.hear(Data([7, 8]))
        let heard = try await ask(webView, "for (let i = 0; i < 200 && !got.length; i++) await new Promise((r) => setTimeout(r, 10)); return got.join(' ')")
        XCTAssertEqual(heard, "Uint8Array:7,8")
        _ = try await ask(webView, "ch.leave(); return ''")
        runner.hear(Data([5]))
        let left = try await ask(webView, "await new Promise((r) => setTimeout(r, 200)); return String(got.length)")
        XCTAssertEqual(left, "1")
    }

    func testThePersonIsAskedFirst() async throws {
        var links: [URL] = []
        var words: [String] = []
        let doors = WebxdcDoors(toChat: { text, file in words.append("\(text)|\(file?.name ?? "")|\(file?.size ?? 0)"); return true }, openLink: { links.append($0) })
        let runnerApp = try await run(WebxdcFakeApp(files: ["index.html": Self.page, "app.js": ""]), doors: doors)
        let runner = runnerApp.runner
        let webView = runnerApp.webView
        _ = try await ask(webView, "const a = document.createElement('a'); a.href = 'https://example.org/x'; document.body.append(a); a.click(); return ''")
        try await until("the link's question") { runner.question != nil }
        XCTAssertEqual(runner.question?.text, "This opens https://example.org/x on example.org, an external website. It may compromise your privacy.")
        XCTAssertEqual(links, [])
        runner.reply("")
        try await until("the link") { links.count == 1 }

        _ = try await ask(webView, "window.said = 'waiting'; webxdc.sendToChat({ text: 'hi', file: { name: 'a.txt', plainText: 'abc' } }).then(() => { said = 'in'; }, (e) => { said = e.message; }); return ''")
        try await until("the question") { runner.question != nil }
        XCTAssertEqual(words, [])
        runner.reply(nil)
        let declined = try await ask(webView, "for (let i = 0; i < 200 && said === 'waiting'; i++) await new Promise((r) => setTimeout(r, 10)); return said")
        XCTAssertEqual(declined, "declined")
        // just told no, it is not asked again for a while
        let busy = try await ask(webView, "return await webxdc.sendToChat({ text: 'hi' }).then(() => 'in', (e) => e.message)")
        XCTAssertEqual(busy, "busy")
        XCTAssertNil(runner.question)

        let nextApp = try await run(WebxdcFakeApp(files: ["index.html": Self.page, "app.js": ""], thread: "t9"), doors: doors)
        let next = nextApp.runner
        let page = nextApp.webView
        _ = try await ask(page, "webxdc.sendToChat({ text: 'hi', file: { name: 'a.txt', plainText: 'abc' } }); return ''")
        try await until("the second question") { next.question != nil }
        next.reply("")
        try await until("the words") { !words.isEmpty }
        XCTAssertEqual(words, ["hi|a.txt|3"])
        // the chat is under the app
        try await until("the bar") { next.isMinimized }
        XCTAssertFalse(next.hasEnded)
    }
}

// MARK: - Put aside
extension WebxdcSealTests {
    /// out of the window webkit itself says it is hidden; moves and live data go on, nothing comes over another chat
    func testAnAppPutAsideGoesOnAndAsksNothing() async throws {
        var links: [URL] = []
        let app = WebxdcFakeApp(files: ["index.html": Self.page, "app.js": "window.got = [];"], thread: "aside-\(UUID().uuidString)")
        let running = try await run(app, doors: WebxdcDoors(toChat: { _, _ in true }, openLink: { links.append($0) }))
        let runner = running.runner
        let webView = running.webView
        let window = try XCTUnwrap(windows.last)
        _ = try await ask(webView, """
        window.seen = []; document.addEventListener("visibilitychange", () => seen.push(document.visibilityState));
        await webxdc.setUpdateListener((u) => got.push("u" + u.serial), 0);
        window.ch = webxdc.joinRealtimeChannel(); ch.setListener((d) => got.push("r" + d[0])); return "";
        """)
        runner.minimize()
        webView.removeFromSuperview()
        for _ in 0 ..< 300 {
            if try await ask(webView, "return document.visibilityState") == "hidden" { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        app.updates = [["serial": 1, "payload": "1"]]
        runner.pump()
        runner.hear(Data([7]))
        let got = try await ask(webView, "for (let i = 0; i < 20 && got.length < 2; i++) await new Promise((r) => setTimeout(r, 100)); return got.sort().join(' ')")
        XCTAssertEqual(got, "r7 u1")
        _ = try await ask(webView, "ch.send(new Uint8Array([1])); return ''")
        try await until("live data out") { running.transport.sent.contains { $0.method == "send_realtime" } }

        let refused = try await ask(webView, "return await webxdc.sendToChat({ text: 'hi' }).then(() => 'in', (e) => e.message)")
        XCTAssertEqual(refused, "busy")
        _ = try await ask(webView, """
        const a = document.createElement("a"); a.href = "https://example.org/x"; document.body.append(a); a.click();
        const f = document.createElement("input"); f.type = "file"; document.body.append(f); f.click();
        const s = navigator.share ? navigator.share({ text: "x" }).then(() => "shared", (e) => e.name) : "none"; window.shared = s; return "";
        """)
        try await Task.sleep(for: .seconds(1))
        XCTAssertNil(runner.question)
        XCTAssertEqual(links, [])
        let presented = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
            .compactMap { $0.rootViewController?.presentedViewController }
        XCTAssertEqual(presented, [])

        // the page's own window waits for the person
        _ = try await ask(webView, "setTimeout(() => { got.push('c' + confirm('Sure?')); }, 300); return ''")
        try await until("the confirm held") { runner.isWaiting }
        XCTAssertNil(runner.question)
        window.addSubview(webView)
        runner.restore()
        XCTAssertFalse(runner.isWaiting)
        try await until("the confirm") { runner.question != nil }
        runner.reply("")
        let after = try await ask(webView, "for (let i = 0; i < 100 && (!got.includes('ctrue') || seen.length < 2); i++) await new Promise((r) => setTimeout(r, 20)); return got.includes('ctrue') + ' ' + seen.join(' ')")
        XCTAssertEqual(after, "true hidden visible")
    }

    /// the system took its page while it was put aside: loaded again only once it is wanted, with what it kept
    func testAPageThatDiedPutAsideIsLoadedAgain() async throws {
        let app = WebxdcFakeApp(files: ["index.html": Self.page, "app.js": "window.born = true;"], thread: "dead-\(UUID().uuidString)")
        let running = try await run(app)
        let runner = running.runner
        let webView = running.webView
        let window = try XCTUnwrap(windows.last)
        _ = try await ask(webView, "localStorage.setItem('k', 'kept'); await webxdc.setUpdateListener(() => {}, 0); window.old = true; return ''")
        try await Task.sleep(for: .seconds(1))
        runner.minimize()
        webView.removeFromSuperview()
        let kill = NSSelectorFromString("_killWebContentProcess")
        guard webView.responds(to: kill) else { return XCTFail("no way to end the page") }
        webView.perform(kill)
        try await Task.sleep(for: .seconds(2))
        XCTAssertFalse(runner.hasEnded)
        app.updates = [["serial": 1, "payload": "1"]]
        runner.pump()
        window.addSubview(webView)
        runner.restore()
        var said = ""
        for _ in 0 ..< 300 where said != "true undefined kept" {
            try await Task.sleep(for: .milliseconds(50))
            said = (try? await ask(webView, "return [window.born, window.old, localStorage.getItem('k')].map(String).join(' ')")) ?? ""
        }
        XCTAssertEqual(said, "true undefined kept")
        let moves = try await ask(webView, "const g = []; await webxdc.setUpdateListener((u) => g.push(u.serial), 0); return g.join(' ')")
        XCTAssertEqual(moves, "1")
        XCTAssertFalse(runner.hasEnded)
    }
}

/// answers every connection with a small page, and counts them
private final class CountingServer: @unchecked Sendable {
    private let listener: NWListener
    private let lock = NSLock()
    private var connections = 0

    init() throws {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: parameters)
    }

    var count: Int { lock.withLock { connections } }

    func reset() { lock.withLock { connections = 0 } }

    func start() async throws -> Int {
        listener.newConnectionHandler = { [weak self] connection in
            self?.lock.withLock { self?.connections += 1 }
            connection.start(queue: .global())
            connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { _, _, _, _ in
                let reply = "HTTP/1.1 200 OK\r\nContent-Length: 2\r\nConnection: close\r\nAccess-Control-Allow-Origin: *\r\n\r\nok"
                connection.send(content: Data(reply.utf8), completion: .contentProcessed { _ in connection.cancel() })
            }
        }
        listener.start(queue: .global())
        for _ in 0 ..< 500 {
            if let port = listener.port, port.rawValue != 0, listener.state == .ready { return Int(port.rawValue) }
            try await Task.sleep(for: .milliseconds(10))
        }
        throw XMPPError(.timeout, "no port")
    }

    func stop() { listener.cancel() }
}
