import Foundation
import Network
import WebKit

/// what holds an app back from the network, each on its own: the policy on every response, a rule list that stops all but
/// the app's own files, a proxy nothing answers at, and no peer connections
@MainActor
enum WebxdcSeal {
    nonisolated static let scheme = "webxdc"

    /// anotherim-js APP_CSP, with what its shells add
    nonisolated static let policy =
        "default-src 'self'; style-src 'self' 'unsafe-inline' blob:; font-src 'self' data: blob:; "
        + "script-src 'self' 'unsafe-inline' 'unsafe-eval' blob:; connect-src 'self' data: blob:; "
        + "img-src 'self' data: blob:; media-src 'self' data: blob:; webrtc 'block'; base-uri 'self'; form-action 'self'"

    nonisolated static func host(_ instance: String) -> String {
        "\(instance).localhost"
    }

    nonisolated static func root(_ instance: String) -> URL? {
        URL(string: "\(scheme)://\(host(instance))/index.html")
    }

    nonisolated static func isOwn(_ url: URL, instance: String) -> Bool {
        url.scheme?.lowercased() == scheme && url.host?.lowercased() == host(instance)
    }

    private static let rules = #"""
    [{"trigger": {"url-filter": ".*"}, "action": {"type": "block"}},
    {"trigger": {"url-filter": "^webxdc://"}, "action": {"type": "ignore-previous-rules"}},
    {"trigger": {"url-filter": "^data:"}, "action": {"type": "ignore-previous-rules"}},
    {"trigger": {"url-filter": "^blob:"}, "action": {"type": "ignore-previous-rules"}},
    {"trigger": {"url-filter": "^about:"}, "action": {"type": "ignore-previous-rules"}}]
    """#

    /// throws rather than run an app without the rules
    static func configuration(instance: String, files: WebxdcFiles) async throws -> WKWebViewConfiguration {
        guard let list = try await WKContentRuleListStore.default().compileContentRuleList(forIdentifier: "webxdc", encodedContentRuleList: rules),
              let id = WebxdcRules.storeID(instance)
        else { throw XMPPError(.internalError, "webxdc: no rules") }
        let store = WKWebsiteDataStore(forIdentifier: id)
        store.proxyConfigurations = [ProxyConfiguration(httpCONNECTProxy: .hostPort(host: "127.0.0.1", port: 9), tlsOptions: nil)]
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = store
        configuration.setURLSchemeHandler(files, forURLScheme: scheme)
        configuration.allowsInlineMediaPlayback = true
        configuration.preferences.isFraudulentWebsiteWarningEnabled = false
        // put aside it goes on slowly; the system's default stops a page out of the window
        configuration.preferences.inactiveSchedulingPolicy = .throttle
        configuration.userContentController.add(list)
        configuration.userContentController.addUserScript(
            WKUserScript(source: WebxdcScript.noCalls, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: .page)
        )
        return configuration
    }

    /// false while a web view still has it
    static func removeStorage(_ instance: String) async -> Bool {
        guard let id = WebxdcRules.storeID(instance) else { return true }
        do {
            try await WKWebsiteDataStore.remove(forIdentifier: id)
            return true
        } catch {
            return false
        }
    }
}

/// serves an app's files out of memory on its own host; nothing is unpacked to disk
@MainActor
final class WebxdcFiles: NSObject, WKURLSchemeHandler {
    private let instance: String
    private let read: (String) async throws -> Data
    private var running: [ObjectIdentifier: Task<Void, Never>] = [:]

    init(instance: String, read: @escaping (String) async throws -> Data) {
        self.instance = instance
        self.read = read
    }

    func webView(_: WKWebView, start task: any WKURLSchemeTask) {
        let key = ObjectIdentifier(task)
        running[key] = Task { [weak self] in
            guard let self else { return }
            let answer = await answer(task.request)
            // a task told to stop must not be spoken to again
            guard !Task.isCancelled, running.removeValue(forKey: key) != nil else { return }
            task.didReceive(answer.response)
            task.didReceive(answer.body)
            task.didFinish()
        }
    }

    func webView(_: WKWebView, stop task: any WKURLSchemeTask) {
        running.removeValue(forKey: ObjectIdentifier(task))?.cancel()
    }

    func answer(_ request: URLRequest) async -> (response: URLResponse, body: Data) {
        let url = request.url ?? URL(fileURLWithPath: "/")
        let method = request.httpMethod ?? "GET"
        guard method == "GET" || method == "HEAD" else { return Self.reply(url, status: 405) }
        guard WebxdcSeal.isOwn(url, instance: instance), let name = Self.name(url), let data = try? await read(name) else {
            return Self.reply(url, status: 404)
        }
        let type = WebxdcRules.contentType(name)
        guard let range = Self.range(request.value(forHTTPHeaderField: "Range"), size: data.count) else {
            return Self.reply(url, status: 200, type: type, body: data, sendsBody: method == "GET")
        }
        return Self.reply(
            url, status: 206, type: type, body: data.subdata(in: range),
            extra: ["Content-Range": "bytes \(range.lowerBound)-\(range.upperBound - 1)/\(data.count)"], sendsBody: method == "GET"
        )
    }

    /// the file a url names, nil for one that climbs out
    nonisolated static func name(_ url: URL) -> String? {
        let parts = url.path(percentEncoded: false).split(separator: "/").filter { $0 != "." }
        guard !parts.contains("..") else { return nil }
        return parts.isEmpty ? "index.html" : parts.joined(separator: "/")
    }

    /// `bytes=a-b`, `bytes=a-` and `bytes=-n`, as media asks; anything else gets the whole file
    nonisolated static func range(_ header: String?, size: Int) -> Range<Int>? {
        guard let header, header.hasPrefix("bytes="), size > 0 else { return nil }
        let ends = header.dropFirst(6).split(separator: "-", omittingEmptySubsequences: false)
        guard ends.count == 2 else { return nil }
        if ends[0].isEmpty {
            guard let count = Int(ends[1]), count > 0 else { return nil }
            return max(0, size - count) ..< size
        }
        guard let start = Int(ends[0]), start >= 0, start < size else { return nil }
        let end = Int(ends[1]).map { min($0, size - 1) } ?? size - 1
        return end >= start ? start ..< end + 1 : nil
    }

    private nonisolated static func reply(
        _ url: URL, status: Int, type: String = "text/plain; charset=utf-8", body: Data = Data(), extra: [String: String] = [:], sendsBody: Bool = true
    ) -> (response: URLResponse, body: Data) {
        let headers = [
            "Content-Type": type,
            "Content-Length": String(body.count),
            "Content-Security-Policy": WebxdcSeal.policy,
            "X-Content-Type-Options": "nosniff",
            "X-DNS-Prefetch-Control": "off",
            "Referrer-Policy": "no-referrer",
            "Cache-Control": "no-store",
            "Accept-Ranges": "bytes"
        ].merging(extra) { $1 }
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)
            ?? URLResponse(url: url, mimeType: nil, expectedContentLength: 0, textEncodingName: nil)
        return (response, sendsBody ? body : Data())
    }
}
