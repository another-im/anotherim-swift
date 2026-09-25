import Foundation
import UIKit
import UniformTypeIdentifiers
import WebKit

/// One `importFiles` call the app made, answered by the sheet's file picker
/// (`WebxdcRunner.completeImport`).
struct WebxdcImportRequest: Identifiable, Equatable, Sendable {
    let id: Int
    let multiple: Bool
    /// `.png`-style extensions and media types the app asked for.
    let extensions: [String]
    let mimeTypes: [String]

    /// What the picker may offer; everything when the app named nothing usable.
    var contentTypes: [UTType] {
        var types: [UTType] = []
        for ext in extensions {
            let bare = ext.hasPrefix(".") ? String(ext.dropFirst()) : ext
            if !bare.isEmpty, let type = UTType(filenameExtension: bare) { types.append(type) }
        }
        for mime in mimeTypes {
            if let type = UTType(mimeType: mime) { types.append(type) }
        }
        return types.isEmpty ? [.item] : types
    }
}

/// A JavaScript `alert()` or `confirm()` the app raised, shown by the sheet.
struct WebxdcDialog: Identifiable, Equatable, Sendable {
    let id: UUID
    let message: String
    let isConfirm: Bool
}

/// Runs one WebXDC app (TACKY-MIGRATION.md §8.4, WEBXDC.md §3): asks the
/// backend to unpack the `.xdc` under the cache, serves it to a `WKWebView`
/// on a scheme of its own (`WebxdcSchemeHandler`), answers the API script's
/// messages and relays the instance's updates both ways.
///
/// - `sendUpdate` → `webxdc send`; the app hears its own update back through
///   the listener, as the spec has it, because the backend emits `webxdc
///   Update` for it.
/// - `setUpdateListener(cb, serial)` → `webxdc updates since serial`, replayed
///   into the page with `window.__webxdcDeliver`, then every `.webxdcUpdate`
///   event for this instance the same way. Events that arrive while the
///   replay is in flight are queued behind it; serials already delivered are
///   never delivered twice.
/// - `sendToChat` writes the file beside the app in the cache and hands
///   `(fileURL?, text)` to `onSendToChat`, which the sheet's owner sets; the
///   composer is not wired here.
/// - `importFiles` → `importRequest`, which the sheet answers with a file
///   picker and `completeImport`.
/// - A navigation out of the app's origin is cancelled and offered to the
///   system browser through `externalLink`; `window.open` and `target=_blank`
///   go the same way.
@MainActor
final class WebxdcRunner: ObservableObject {
    enum Phase: Equatable {
        case preparing
        case running
        case failed(String)
    }

    private enum Listening: Equatable {
        /// The app has not asked for updates: live ones are dropped, the replay brings them.
        case idle
        /// The replay is being fetched: live ones wait behind it.
        case loading
        case live
    }

    @Published private(set) var phase: Phase = .preparing
    /// The manifest's name once unpacked, the attachment's name before.
    @Published private(set) var name: String
    @Published private(set) var icon: UIImage?
    /// The instance's live line, as the events keep it.
    @Published private(set) var document: String
    @Published private(set) var summary: String
    /// A link out of the app the user is asked about; the sheet opens or drops it.
    @Published var externalLink: URL?
    /// The app's `importFiles` waiting for the picker.
    @Published private(set) var importRequest: WebxdcImportRequest?
    /// The app's `alert()`/`confirm()` waiting for the user.
    @Published private(set) var dialog: WebxdcDialog?

    /// `sendToChat`'s outcome: the file written beside the app (`nil` when
    /// the app sent text alone) and the text. The chat screen wires this into
    /// its composer; unset, the request is logged and dropped.
    var onSendToChat: ((URL?, String) -> Void)?

    let webView: WKWebView
    /// `webxdc-<hash>`: the app's origin.
    let scheme: String
    let instance: String

    private let env: AppEnvironment
    private let owner: BareJID
    private let chat: BareJID
    private let message: TackyMessage
    private let attachment: TackyAttachment
    private let fileURL: URL
    /// `<cache>/webxdc/<hash>`: the unpacked app.
    private let directory: URL
    /// `<cache>/webxdc/<hash>.sent`: what `sendToChat` wrote, outside what is served.
    private let sentDirectory: URL
    private let schemeHandler: WebxdcSchemeHandler
    private let bridge: WebxdcBridge
    private let webDelegate: WebxdcWebDelegate
    private var eventsTask: Task<Void, Never>?
    private var listening: Listening = .idle
    private var listenGeneration = 0
    private var queued: [(update: WebxdcUpdate, maxSerial: Int)] = []
    private var maxDelivered = 0
    private var dialogContinuation: CheckedContinuation<Bool, Never>?
    private var isStarting = false
    private var bridgeInstalled = false

    private static let maxImportBytes = 32 * 1024 * 1024
    private static let openableSchemes: Set<String> = ["http", "https", "mailto", "xmpp", "tel", "sms"]

    init(env: AppEnvironment, owner: BareJID, chat: BareJID, message: TackyMessage, attachment: TackyAttachment, fileURL: URL) {
        self.env = env
        self.owner = owner
        self.chat = chat
        self.message = message
        self.attachment = attachment
        self.fileURL = fileURL
        instance = attachment.webxdc
        name = attachment.name.isEmpty ? String(localized: "Webxdc.card.kind", defaultValue: "App") : attachment.name
        document = attachment.document
        summary = attachment.summary

        scheme = WebxdcScheme.name(account: owner.rawValue, chat: chat.rawValue, instance: attachment.webxdc)
        let hash = WebxdcScheme.hash(ofScheme: scheme)
        let cache = (try? TackyConfiguration.directories())?.cache
            ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let base = cache.appendingPathComponent("webxdc", isDirectory: true)
        directory = base.appendingPathComponent(hash, isDirectory: true)
        sentDirectory = base.appendingPathComponent(hash + ".sent", isDirectory: true)

        schemeHandler = WebxdcSchemeHandler(scheme: scheme)
        bridge = WebxdcBridge()
        webDelegate = WebxdcWebDelegate()

        let configuration = WKWebViewConfiguration()
        configuration.setURLSchemeHandler(schemeHandler, forURLScheme: scheme)
        configuration.allowsInlineMediaPlayback = true
        configuration.mediaTypesRequiringUserActionForPlayback = []
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        configuration.defaultWebpagePreferences.allowsContentJavaScript = true
        webView = WKWebView(frame: .zero, configuration: configuration)
        webView.allowsBackForwardNavigationGestures = false
        webView.allowsLinkPreview = false
        webView.scrollView.bounces = false
        #if DEBUG
            webView.isInspectable = true
        #endif
    }

    /// The bridge and the delegates, put in place for a run and taken out by `stop`.
    private func attach() {
        bridge.runner = self
        webDelegate.runner = self
        webView.navigationDelegate = webDelegate
        webView.uiDelegate = webDelegate
        if !bridgeInstalled {
            webView.configuration.userContentController.add(bridge, name: WebxdcScheme.bridgeName)
            bridgeInstalled = true
        }
    }

    // MARK: - Lifecycle

    /// Unpack and load; safe to call again after a failure.
    func start() async {
        guard !isStarting, phase != .running else { return }
        isStarting = true
        defer { isStarting = false }
        phase = .preparing
        guard !instance.isEmpty else {
            fail(String(localized: "Webxdc.error.notAnApp", defaultValue: "This file is not an app."))
            return
        }
        let runtime: XMPPRuntime
        do {
            runtime = try env.xmppRuntime()
        } catch {
            fail(error.localizedDescription)
            return
        }
        let api = runtime.api
        let fileManager = FileManager.default
        // The .xdc is the record; the directory is a copy, made fresh each start.
        try? fileManager.removeItem(at: directory)
        do {
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        } catch {
            fail(error.localizedDescription)
            return
        }
        let acc = owner.rawValue
        let chatJID = chat.rawValue
        let xdcPath = fileURL.path
        let dirPath = directory.path
        let unpacked: (info: WebxdcInfo, who: WebxdcSelf)
        do {
            async let extracted = api.webxdcExtract(acc, path: xdcPath, dir: dirPath)
            async let me = api.webxdcSelf(acc, chat: chatJID)
            unpacked = try await (extracted, me)
        } catch {
            fail(error.localizedDescription)
            return
        }
        let info = unpacked.info
        let who = unpacked.who
        guard fileManager.fileExists(atPath: directory.appendingPathComponent("index.html").path) else {
            fail(String(localized: "Webxdc.error.noIndex", defaultValue: "This app has no index.html."))
            return
        }
        if !info.name.isEmpty {
            name = info.name
        }
        if let image = WebxdcIcon.image(dataURI: info.icon) {
            icon = image
        }
        schemeHandler.directory = directory
        schemeHandler.apiScript = Data(WebxdcScheme.apiScript(selfAddress: who.address, selfName: who.name).utf8)
        guard let root = WebxdcScheme.rootURL(scheme: scheme) else {
            fail(String(localized: "Webxdc.error.noIndex", defaultValue: "This app has no index.html."))
            return
        }
        listening = .idle
        queued.removeAll()
        maxDelivered = 0
        attach()
        phase = .running
        webView.load(URLRequest(url: root))
        subscribe(to: runtime)
    }

    /// Stop relaying, drop the page and free the bridge; the sheet calls it on the way out.
    func stop() {
        eventsTask?.cancel()
        eventsTask = nil
        listening = .idle
        queued.removeAll()
        answerDialog(false)
        importRequest = nil
        webView.stopLoading()
        webView.navigationDelegate = nil
        webView.uiDelegate = nil
        if bridgeInstalled {
            webView.configuration.userContentController.removeScriptMessageHandler(forName: WebxdcScheme.bridgeName)
            bridgeInstalled = false
        }
        bridge.runner = nil
        webDelegate.runner = nil
        if phase == .running {
            phase = .preparing
        }
    }

    private func fail(_ message: String) {
        env.logger.log("webxdc", .error, "app failed", ["instance": instance, "error": message])
        phase = .failed(message)
    }

    private func subscribe(to runtime: XMPPRuntime) {
        eventsTask?.cancel()
        eventsTask = Task { [weak self] in
            let events = await runtime.events()
            for await event in events {
                guard let self else { return }
                if Task.isCancelled { return }
                self.handle(event)
            }
        }
    }

    // MARK: - Updates in

    private func handle(_ event: XMPPEvent) {
        guard event.account == owner,
              case .webxdcUpdate(let jid, let instance, let update, let document, let summary, let maxSerial) = event.kind,
              instance == self.instance,
              ChatEntry.stripJoin(jid) == chat.rawValue
        else { return }
        // The event carries the instance's line as the store now has it,
        // which an update naming only a payload leaves as it was.
        if !document.isEmpty, document != self.document {
            self.document = document
        }
        if !summary.isEmpty, summary != self.summary {
            self.summary = summary
        }
        switch listening {
        case .idle:
            break
        case .loading:
            queued.append((update, maxSerial))
        case .live:
            push([update], maxSerial: maxSerial)
        }
    }

    private func startListening(since: Int) {
        listening = .loading
        queued.removeAll()
        maxDelivered = since
        listenGeneration += 1
        let generation = listenGeneration
        Task { [weak self] in
            guard let self else { return }
            guard let api = try? env.api() else {
                self.push([], maxSerial: since)
                self.listening = .live
                return
            }
            var updates: [WebxdcUpdate] = []
            do {
                updates = try await api.webxdcUpdates(owner.rawValue, chat: chat.rawValue, instance: instance, since: since)
            } catch {
                env.logger.log("webxdc", .warn, "updates failed", ["instance": instance, "error": error.localizedDescription])
            }
            guard generation == self.listenGeneration, self.listening == .loading else { return }
            let maxSerial = max(since, updates.map(\.serial).max() ?? 0)
            self.push(updates, maxSerial: maxSerial)
            self.listening = .live
            let waiting = self.queued
            self.queued.removeAll()
            for entry in waiting {
                self.push([entry.update], maxSerial: entry.maxSerial)
            }
        }
    }

    /// `window.__webxdcDeliver(list, maxSerial)`: the updates newer than
    /// what the page has, in serial order; an empty list still resolves the
    /// listener's promise.
    private func push(_ updates: [WebxdcUpdate], maxSerial: Int) {
        let fresh = updates.filter { $0.serial > maxDelivered }.sorted { $0.serial < $1.serial }
        if let last = fresh.last {
            maxDelivered = last.serial
        }
        let ceiling = max(maxSerial, maxDelivered)
        let list = JSONValue.array(fresh.map { update in
            .object([
                "serial": .number(Double(update.serial)),
                "max_serial": .number(Double(max(ceiling, update.serial))),
                "payload": .string(update.payload),
                "info": .string(update.info),
                "document": .string(update.document),
                "summary": .string(update.summary)
            ])
        })
        evaluate("if (window.__webxdcDeliver) { window.__webxdcDeliver(\(list.serialized()), \(ceiling)); }")
    }

    private func evaluate(_ script: String) {
        let logger = env.logger
        webView.evaluateJavaScript(script) { _, error in
            if let error {
                logger.log("webxdc", .warn, "script failed", ["error": error.localizedDescription])
            }
        }
    }

    // MARK: - Messages from the page

    /// One `postMessage` of the API script, already read as JSON.
    func receive(_ body: JSONValue) {
        switch body["webxdc"].stringValue {
        case "sendUpdate":
            sendUpdate(body)
        case "listen":
            startListening(since: max(0, body["serial"].intValue))
        case "sendToChat":
            sendToChat(body)
        case "importFiles":
            importRequest = WebxdcImportRequest(
                id: body["id"].intValue,
                multiple: body["multiple"].boolValue,
                extensions: body["extensions"].stringArray,
                mimeTypes: body["mimeTypes"].stringArray
            )
        case "openLink":
            if let url = URL(string: body["url"].stringValue) {
                askToOpen(url)
            }
        default:
            env.logger.log("webxdc", .debug, "unknown message", ["kind": body["webxdc"].stringValue])
        }
    }

    private func sendUpdate(_ body: JSONValue) {
        guard let api = try? env.api() else { return }
        let payload = body["payload"].string
        let info = body["info"].stringValue
        let document = body["document"].stringValue
        let summary = body["summary"].stringValue
        let acc = owner.rawValue
        let chatJID = chat.rawValue
        let instanceID = instance
        Task {
            await api.webxdcSend(
                acc, chat: chatJID, instance: instanceID,
                payload: payload,
                info: info.isEmpty ? nil : info,
                document: document.isEmpty ? nil : document,
                summary: summary.isEmpty ? nil : summary
            )
        }
    }

    private func sendToChat(_ body: JSONValue) {
        let text = body["text"].stringValue
        let name = Self.safeFileName(body["name"].stringValue)
        var written: URL?
        if !name.isEmpty, let data = Data(base64Encoded: body["base64"].stringValue, options: .ignoreUnknownCharacters) {
            let stamp = String(Int64(Date().timeIntervalSince1970 * 1000))
            let folder = sentDirectory.appendingPathComponent(stamp, isDirectory: true)
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let url = folder.appendingPathComponent(name)
                try data.write(to: url, options: .atomic)
                written = url
            } catch {
                env.logger.log("webxdc", .warn, "sendToChat file not written", ["error": error.localizedDescription])
            }
        }
        guard written != nil || !text.isEmpty else { return }
        if let onSendToChat {
            onSendToChat(written, text)
        } else {
            env.logger.log("webxdc", .warn, "sendToChat with no composer wired", ["instance": instance])
        }
    }

    /// The last path component with the characters a file name cannot carry taken out.
    private static func safeFileName(_ value: String) -> String {
        let component = (value as NSString).lastPathComponent
            .replacingOccurrences(of: "\\", with: "_")
            .replacingOccurrences(of: ":", with: "_")
        let name = component.unicodeScalars
            .filter { !CharacterSet.controlCharacters.contains($0) }
            .map(String.init)
            .joined()
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return name == "." || name == ".." ? "" : name
    }

    // MARK: - importFiles

    /// The picker's outcome for `importRequest`; files too big are left out.
    func completeImport(_ result: Result<[URL], any Error>) {
        guard let request = importRequest else { return }
        importRequest = nil
        var files: [JSONValue] = []
        if case .success(let urls) = result {
            for url in urls {
                let scoped = url.startAccessingSecurityScopedResource()
                defer {
                    if scoped { url.stopAccessingSecurityScopedResource() }
                }
                guard let data = try? Data(contentsOf: url) else { continue }
                guard data.count <= Self.maxImportBytes else {
                    env.logger.log("webxdc", .warn, "import skipped, too big", ["name": url.lastPathComponent])
                    continue
                }
                let type = UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
                files.append(.object([
                    "name": .string(url.lastPathComponent),
                    "type": .string(type),
                    "base64": .string(data.base64EncodedString())
                ]))
            }
        }
        evaluate("if (window.__webxdcImported) { window.__webxdcImported(\(request.id), \(JSONValue.array(files).serialized())); }")
    }

    /// The picker went away without an answer: the app's promise resolves
    /// with no files, after a moment in case the answer is on its way.
    func importDismissed() {
        guard let request = importRequest else { return }
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            guard let self, self.importRequest?.id == request.id else { return }
            self.completeImport(.success([]))
        }
    }

    // MARK: - Links out

    /// A navigation the policy stopped: offered to the system when it is a
    /// kind the system opens, dropped otherwise.
    func askToOpen(_ url: URL) {
        guard let scheme = url.scheme?.lowercased(), Self.openableSchemes.contains(scheme) else { return }
        externalLink = url
    }

    // MARK: - alert() and confirm()

    /// Show the page's dialog and wait for the answer (`true` for OK).
    func present(_ dialog: WebxdcDialog) async -> Bool {
        answerDialog(false)
        return await withCheckedContinuation { continuation in
            dialogContinuation = continuation
            self.dialog = dialog
        }
    }

    func answerDialog(_ ok: Bool) {
        dialog = nil
        let continuation = dialogContinuation
        dialogContinuation = nil
        continuation?.resume(returning: ok)
    }

    /// The alert closed; if no button answered it, answer no.
    func dialogDismissed() {
        guard let pending = dialog else { return }
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard let self, self.dialog?.id == pending.id else { return }
            self.answerDialog(false)
        }
    }

    // MARK: - Delegate hooks

    fileprivate func policy(for action: WKNavigationAction) -> WKNavigationActionPolicy {
        guard let url = action.request.url else { return .cancel }
        if WebxdcScheme.isOurs(url, scheme: scheme) {
            // A target=_blank inside the app: no new window, the same view.
            guard action.targetFrame != nil else {
                webView.load(action.request)
                return .cancel
            }
            return .allow
        }
        if url.scheme?.lowercased() == "about" {
            return .allow
        }
        askToOpen(url)
        return .cancel
    }

    fileprivate func contentProcessTerminated() {
        guard phase == .running, let root = WebxdcScheme.rootURL(scheme: scheme) else { return }
        listening = .idle
        queued.removeAll()
        webView.load(URLRequest(url: root))
    }
}

// MARK: - The bridge

/// `window.webkit.messageHandlers.webxdc`: the content controller keeps a
/// strong reference to this, so it holds the runner weakly.
@MainActor
private final class WebxdcBridge: NSObject, WKScriptMessageHandler {
    weak var runner: WebxdcRunner?

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.name == WebxdcScheme.bridgeName, let body = try? JSONValue.fromFoundation(message.body) else { return }
        runner?.receive(body)
    }
}

// MARK: - Navigation and UI

/// The navigation policy (nothing leaves the app's origin unasked) and the
/// page's dialogs and popups.
@MainActor
private final class WebxdcWebDelegate: NSObject, WKNavigationDelegate, WKUIDelegate {
    weak var runner: WebxdcRunner?

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
        runner?.policy(for: navigationAction) ?? .cancel
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        runner?.contentProcessTerminated()
    }

    /// `window.open` and `target=_blank`: never a window; in-app targets load
    /// here, others are asked about.
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        _ = runner?.policy(for: navigationAction)
        return nil
    }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo) async {
        guard let runner else { return }
        _ = await runner.present(WebxdcDialog(id: UUID(), message: message, isConfirm: false))
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo) async -> Bool {
        guard let runner else { return false }
        return await runner.present(WebxdcDialog(id: UUID(), message: message, isConfirm: true))
    }

    func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?, initiatedByFrame frame: WKFrameInfo) async -> String? {
        nil
    }
}
