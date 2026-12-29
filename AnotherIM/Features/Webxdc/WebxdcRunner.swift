import Observation
import UIKit
import WebKit

/// the ways out of an app, each taken only after the person's yes
struct WebxdcDoors {
    /// into the message box; whether it was taken
    var toChat: @MainActor (_ text: String, _ file: PickedAttachment?) -> Bool = { _, _ in false }
    var openLink: @MainActor (URL) -> Void = { _ in }
}

/// a question over a running app
struct WebxdcQuestion: Identifiable {
    let id = UUID()
    let title: String
    let text: String
    let yes: String
    var hasNo = true
    /// `prompt()`: what the field starts with
    var field: String?
    /// an app that asks over and over can be closed from its question
    var offersClosing = false
}

/// one running app: its sealed web view, the updates handed down in order, and its questions one at a time
@MainActor
@Observable
final class WebxdcRunner: NSObject, Identifiable {
    let place: WebxdcPlace
    let app: TackyTypes.WebxdcApp
    let sender: String
    let isEncrypted: Bool?
    private(set) var webView: WKWebView?
    private(set) var question: WebxdcQuestion?
    /// what stands in the question's field
    var words = ""
    /// words to show the person a moment
    var notice: String?
    private(set) var hasEnded = false
    /// put aside under the bar: its web view lives on out of the window, where webkit itself tells the page it is hidden
    private(set) var isMinimized = false
    /// beside the chat, not over it: nothing it opens there is covered by it
    @ObservationIgnored var isDocked = false
    /// an update of another's came meanwhile
    private(set) var hasNews = false
    /// a window of the page's own is held until the person is back
    private var isHeld = false

    @ObservationIgnored private let path: String
    @ObservationIgnored private let api: TackyAPI
    @ObservationIgnored private let logger: AppLogger
    @ObservationIgnored private let doors: WebxdcDoors
    @ObservationIgnored private var answer: CheckedContinuation<String?, Never>?
    @ObservationIgnored private var quietUntil: ContinuousClock.Instant?
    @ObservationIgnored private var repliedAt: ContinuousClock.Instant?
    @ObservationIgnored private var panels = 0
    @ObservationIgnored private var bucket = WebxdcBucket()
    @ObservationIgnored private var isListening = false
    @ObservationIgnored private var hasJoined = false
    /// the last serial handed down
    @ObservationIgnored private var handed = 0
    @ObservationIgnored private var pumping: Task<Void, Never>?
    @ObservationIgnored private var sending: Task<Void, Never>?
    /// a new page in the frame: what was read for the last one is not for it
    @ObservationIgnored private var page = 0
    @ObservationIgnored private var files: [String: Data] = [:]
    @ObservationIgnored private var crashedAt: ContinuousClock.Instant?
    /// its page died while it was put aside
    @ObservationIgnored private var isDead = false
    @ObservationIgnored private var returns: [CheckedContinuation<Void, Never>] = []

    init(
        place: WebxdcPlace, app: TackyTypes.WebxdcApp, path: String, sender: String = "", isEncrypted: Bool? = nil, api: TackyAPI,
        logger: AppLogger = AppLogger(), doors: WebxdcDoors = WebxdcDoors()
    ) {
        self.place = place
        self.app = app
        self.path = path
        self.sender = sender
        self.isEncrypted = isEncrypted
        self.api = api
        self.logger = logger
        self.doors = doors
    }

    var sourceCode: URL? {
        guard let url = WebxdcRules.link(app.sourceCodeUrl), url.scheme?.lowercased().hasPrefix("http") == true else { return nil }
        return url
    }

    func start() async throws {
        let handler = WebxdcFiles(instance: place.instance) { [weak self] name in
            guard let self else { throw XMPPError(.cancelled, "") }
            return try await file(name)
        }
        // an app that cannot be read says so instead of opening blank
        _ = try await file("index.html")
        let configuration = try await WebxdcSeal.configuration(instance: place.instance, files: handler)
        guard !hasEnded, let root = WebxdcSeal.root(place.instance) else { return }
        configuration.userContentController.add(WebxdcBridge(runner: self), name: WebxdcScript.bridge)
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = false
        webView.allowsLinkPreview = false
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        self.webView = webView
        webView.load(URLRequest(url: root))
    }

    func stop() {
        guard !hasEnded else { return }
        hasEnded = true
        reply(nil)
        isBack()
        pumping?.cancel()
        if let webView {
            webView.stopLoading()
            webView.configuration.userContentController.removeAllScriptMessageHandlers()
            webView.navigationDelegate = nil
            webView.uiDelegate = nil
        }
        webView = nil
        files = [:]
    }

    /// the keys go to its page
    var hasFocus: Bool {
        func holds(_ view: UIView) -> Bool { view.isFirstResponder || view.subviews.contains(where: holds) }
        return webView.map(holds) ?? false
    }

    // MARK: - Put aside

    /// it stands still until the person answers
    var isWaiting: Bool { isMinimized && (isHeld || question != nil) }

    func minimize() {
        guard !hasEnded, !isMinimized else { return }
        webView?.endEditing(true)
        isMinimized = true
    }

    func restore() {
        guard !hasEnded, isMinimized else { return }
        isMinimized = false
        hasNews = false
        if isDead {
            isDead = false
            webView?.reload()
        }
        Task {
            // an alert put up while the screen still comes never shows
            try? await Task.sleep(for: WebxdcRules.alertClosing)
            if !isMinimized { isBack() }
        }
    }

    private func isBack() {
        let waiting = returns
        returns = []
        waiting.forEach { $0.resume() }
    }

    /// whether the update was another's: our own moves, from here or another device, are no news
    func noteUpdate(_ serial: Int) async {
        guard isMinimized, !hasNews else { return }
        let updates = try? await api.webxdcUpdates(place.account, chat: place.chat, app: place.app, since: serial - 1)
        if isMinimized, !hasEnded, updates?.contains(where: { !$0.isOwn }) == true { hasNews = true }
    }

    // MARK: - Files

    private func file(_ name: String) async throws -> Data {
        if name == "webxdc.js" {
            return Data(WebxdcScript.make(selfAddress: app.selfAddr, selfName: app.selfName, isAppSender: place.isOwn).utf8)
        }
        if let held = files[name] { return held }
        guard app.files.contains(where: { $0.name == name }) else { throw XMPPError(.notFound, name) }
        let data: Data
        do {
            data = try await read(name)
        } catch {
            // no app: a message of ours has moved to the server's stamp since libtacky was last given the file
            guard [.notLoaded, .noApp].contains(WebxdcRefusal(error)) else { throw error }
            _ = try await api.webxdcDescribe(place.account, chat: place.chat, app: place.app, id: place.messageID, path: path)
            data = try await read(name)
        }
        if !hasEnded { files[name] = data }
        return data
    }

    private func read(_ name: String) async throws -> Data {
        try await api.webxdcFile(place.account, chat: place.chat, app: place.app, id: place.messageID, name: name)
    }

    // MARK: - Updates and realtime data

    /// what came since the last one handed down, in order; `backlog` tells the page that all there was is in
    func pump(backlog: Bool = false) {
        guard isListening, !hasEnded else { return }
        let previous = pumping
        let asked = page
        pumping = Task { [weak self] in
            await previous?.value
            guard let self, isListening, !hasEnded, asked == page else { return }
            var updates: [TackyTypes.WebxdcUpdate] = []
            do {
                updates = try await api.webxdcUpdates(place.account, chat: place.chat, app: place.app, since: handed)
            } catch {
                logger.log("[webxdc]", .warn, "updates not read", error: error)
            }
            guard asked == page, !hasEnded else { return }
            updates = updates.filter { $0.serial > self.handed }.sorted { $0.serial < $1.serial }
            handed = updates.last?.serial ?? handed
            guard backlog || !updates.isEmpty else { return }
            tell([
                "webxdc": "updates",
                "backlog": backlog,
                "list": updates.map {
                    [
                        "serial": $0.serial, "max_serial": self.handed, "payload": $0.payload, "info": $0.info, "document": $0.document,
                        "summary": $0.summary
                    ] as [String: Any]
                }
            ])
        }
    }

    func hear(_ data: Data) {
        guard hasJoined, !data.isEmpty else { return }
        tell(["webxdc": "realtime", "data": data.base64EncodedString()])
    }

    private func tell(_ message: [String: Any]) {
        webView?.callAsyncJavaScript(WebxdcScript.deliver, arguments: ["m": message], in: nil, in: .page, completionHandler: nil)
    }

    /// one send after another, so the chat gets them as the app made them
    private func send(_ work: @escaping @MainActor () async -> Void) {
        let previous = sending
        sending = Task {
            await previous?.value
            await work()
        }
    }

    // MARK: - What the page says

    /// everything in it is the app's word: sizes and kinds are checked here again
    fileprivate func take(_ body: [String: Any]) {
        guard !hasEnded else { return }
        switch body["webxdc"] as? String {
        case "listen":
            isListening = true
            handed = max(0, (body["serial"] as? NSNumber)?.intValue ?? 0)
            pump(backlog: true)

        case "update":
            guard let update = WebxdcOutgoing(body) else { return }
            guard bucket.take() else { return logger.log("[webxdc]", .warn, "updates too fast, one dropped") }
            send { [place, api, weak self] in
                do {
                    try await api.webxdcSendUpdate(place.account, chat: place.chat, app: place.app, update: update)
                } catch {
                    self?.notice = WebxdcHost.words(error)
                }
            }

        case "realtime-join":
            hasJoined = true

        case "realtime-leave":
            hasJoined = false

        case "realtime":
            guard hasJoined, let text = body["data"] as? String, text.utf8.count <= WebxdcRules.maxRealtime * 4 / 3 + 4,
                  let data = Data(base64Encoded: text), data.count <= WebxdcRules.maxRealtime
            else { return }
            send { [place, api, logger] in
                do {
                    try await api.webxdcSendRealtime(place.account, chat: place.chat, app: place.app, data: data)
                } catch {
                    logger.log("[webxdc]", .warn, "realtime data not sent", error: error)
                }
            }

        case "send-to-chat":
            guard let id = (body["id"] as? NSNumber)?.intValue else { return }
            Task { await toChat(body, id: id) }

        case "link":
            guard let url = WebxdcRules.link(body["url"]) else { return }
            Task { await openLink(url) }

        default:
            break
        }
    }

    private func toChat(_ body: [String: Any], id: Int) async {
        let text = WebxdcRules.cut(body["text"], to: WebxdcRules.maxChatText)
        let name = AttachmentNaming.sanitizedName(body["name"] as? String)
        var file: PickedAttachment?
        if let name {
            guard let base64 = body["base64"] as? String, base64.utf8.count <= WebxdcRules.maxChatFile * 4 / 3 + 4,
                  let data = Data(base64Encoded: base64), !data.isEmpty, data.count <= WebxdcRules.maxChatFile
            else { return tellSent(id, error: "declined") }
            file = .data(data, name: name)
        }
        guard file != nil || !text.isEmpty else { return tellSent(id, error: "declined") }
        let asked = await ask(WebxdcQuestion(
            title: String(localized: "Webxdc.toChat.title", defaultValue: "Put it in the message box?"),
            text: name.map { String(localized: "Webxdc.toChat.file", defaultValue: "\(app.name) wants to put \($0) into the message box.") }
                ?? String(localized: "Webxdc.toChat.text", defaultValue: "\(app.name) wants to put text into the message box."),
            yes: String(localized: "Webxdc.toChat.put", defaultValue: "Put")
        ))
        guard asked == true else { return tellSent(id, error: asked == nil ? "busy" : "declined") }
        guard doors.toChat(text, file) else { return tellSent(id, error: "declined") }
        tellSent(id, error: nil)
        // the message box is under this screen
        if !isDocked { minimize() }
    }

    private func tellSent(_ id: Int, error: String?) {
        tell(["webxdc": "sent", "id": id, "ok": error == nil, "error": error ?? ""])
    }

    func openLink(_ url: URL) async {
        guard await ask(WebxdcQuestion(
            title: String(localized: "Chat.link.open.title", defaultValue: "Open link?"),
            text: WebxdcRules.linkQuestion(url),
            yes: String(localized: "Chat.link.open", defaultValue: "Open")
        )) == true else { return }
        // an address of ours opens in the screens under this one
        if url.scheme?.lowercased() == "xmpp", !isDocked { minimize() }
        doors.openLink(url)
    }

    // MARK: - Questions

    /// nil: not asked, another one is up, the person has just said no, or the app is put aside
    private func ask(_ question: WebxdcQuestion) async -> Bool? {
        guard !isMinimized else { return nil }
        if let quietUntil, ContinuousClock.now < quietUntil { return nil }
        guard !hasEnded, self.question == nil else { return nil }
        let said = await put(question) != nil
        if !said { quietUntil = .now + WebxdcRules.questionPause }
        return said
    }

    private func put(_ question: WebxdcQuestion) async -> String? {
        // the page's own windows wait for the person to come back to it, never over another chat
        while isMinimized, !hasEnded {
            isHeld = true
            await withCheckedContinuation { returns.append($0) }
        }
        isHeld = false
        // an alert asked for while the last one still closes never shows, and the page would wait for it for good
        if let repliedAt { try? await Task.sleep(until: repliedAt + WebxdcRules.alertClosing, clock: .continuous) }
        guard !hasEnded, self.question == nil else { return nil }
        words = question.field ?? ""
        self.question = question
        return await withCheckedContinuation { answer = $0 }
    }

    /// nil is a no
    func reply(_ text: String?) {
        if question != nil { repliedAt = .now }
        question = nil
        let waiting = answer
        answer = nil
        waiting?.resume(returning: text)
    }

    /// `alert`, `confirm` and `prompt` of the page
    private func panel(_ text: String, hasNo: Bool, field: String? = nil) async -> String? {
        panels += 1
        return await put(WebxdcQuestion(
            title: app.name, text: String(text.prefix(WebxdcRules.maxInfo)), yes: String(localized: .globalOk), hasNo: hasNo, field: field,
            offersClosing: panels > 3
        ))
    }
}

/// the message handler is held by the web view, so it holds the app weakly
private final class WebxdcBridge: NSObject, WKScriptMessageHandler {
    private weak var runner: WebxdcRunner?

    init(runner: WebxdcRunner) {
        self.runner = runner
    }

    func userContentController(_: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let runner, message.frameInfo.isMainFrame, message.frameInfo.securityOrigin.protocol == WebxdcSeal.scheme,
              message.frameInfo.securityOrigin.host == WebxdcSeal.host(runner.place.instance), let body = message.body as? [String: Any]
        else { return }
        runner.take(body)
    }
}

// MARK: - Where its pages may go
extension WebxdcRunner: WKNavigationDelegate {
    func webView(
        _: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void
    ) {
        guard let url = action.request.url, !action.shouldPerformDownload else { return decisionHandler(.cancel) }
        let isMain = action.targetFrame?.isMainFrame ?? true
        let isBlank = !isMain && url.scheme?.lowercased() == "about"
        guard WebxdcSeal.isOwn(url, instance: place.instance) || isBlank else {
            decisionHandler(.cancel)
            if action.navigationType == .linkActivated, WebxdcRules.isLink(url) { Task { await openLink(url) } }
            return
        }
        decisionHandler(.allow)
    }

    func webView(
        _: WKWebView, decidePolicyFor response: WKNavigationResponse, decisionHandler: @escaping @MainActor (WKNavigationResponsePolicy) -> Void
    ) {
        decisionHandler(response.canShowMIMEType ? .allow : .cancel)
    }

    func webView(_: WKWebView, didCommit _: WKNavigation?) {
        page += 1
        isListening = false
        hasJoined = false
        handed = 0
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        if isMinimized {
            // loaded again once it is wanted: the system took it for its memory
            isDead = true
            page += 1
            isListening = false
            hasJoined = false
            return
        }
        let now = ContinuousClock.now
        if let crashedAt, now - crashedAt < .seconds(10) { return stop() }
        crashedAt = now
        webView.reload()
    }
}

// MARK: - What its pages ask of the system
extension WebxdcRunner: WKUIDelegate {
    func webView(_: WKWebView, createWebViewWith _: WKWebViewConfiguration, for action: WKNavigationAction, windowFeatures _: WKWindowFeatures) -> WKWebView? {
        nil
    }

    func webView(_: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame _: WKFrameInfo) async {
        _ = await panel(message, hasNo: false)
    }

    func webView(_: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame _: WKFrameInfo) async -> Bool {
        await panel(message, hasNo: true) != nil
    }

    func webView(
        _: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?, initiatedByFrame _: WKFrameInfo
    ) async -> String? {
        await panel(prompt, hasNo: true, field: defaultText ?? "")
    }

    func webView(
        _: WKWebView, requestMediaCapturePermissionFor _: WKSecurityOrigin, initiatedByFrame _: WKFrameInfo, type _: WKMediaCaptureType,
        decisionHandler: @escaping @MainActor (WKPermissionDecision) -> Void
    ) {
        decisionHandler(.deny)
    }

    func webView(
        _: WKWebView, requestDeviceOrientationAndMotionPermissionFor _: WKSecurityOrigin, initiatedByFrame _: WKFrameInfo,
        decisionHandler: @escaping @MainActor (WKPermissionDecision) -> Void
    ) {
        decisionHandler(.deny)
    }
}
