import CryptoKit
import Foundation

/// an app in a chat: the message that carries it and the instance its thread names
struct WebxdcPlace: Hashable, Sendable {
    let account: String
    /// as libtacky names the chat, a room with its `?join`
    let chat: String
    let app: String
    let messageID: String
    let isOwn: Bool

    init?(message: TackyMessage, account: String, chat: String) {
        guard !message.thread.isEmpty else { return nil }
        self.account = account
        self.chat = chat
        app = message.thread
        messageID = message.rowID
        isOwn = message.isOutgoing
    }

    var instance: String {
        WebxdcRules.instance(account: account, chat: chat, app: app)
    }

    /// the room it is in, or whose private chat it is in
    var room: String? {
        let key = WebxdcRules.chatKey(chat)
        guard let slash = key.firstIndex(of: "/") else { return key == chat ? nil : key }
        return String(key[..<slash])
    }

    func isIn(account: String, chat: String) -> Bool {
        self.account == account && WebxdcRules.chatKey(self.chat) == WebxdcRules.chatKey(chat)
    }
}

/// an update as an app gave it, cut to what one may carry
struct WebxdcOutgoing: Equatable, Sendable {
    let payload: String
    let info: String
    let document: String
    let summary: String

    init?(_ body: [String: Any]) {
        guard let payload = body["payload"] as? String, payload.utf8.count <= WebxdcRules.maxPayload else { return nil }
        self.payload = payload
        info = WebxdcRules.cut(body["info"], to: WebxdcRules.maxInfo)
        document = WebxdcRules.cut(body["document"], to: WebxdcRules.maxDocument)
        summary = WebxdcRules.cut(body["summary"], to: WebxdcRules.maxSummary)
    }
}

/// the limits and names of apps in chats, the same as anotherim-js protocol/webxdc.ts
enum WebxdcRules {
    static let mime = "application/webxdc+zip"

    static let maxPayload = 128_000
    static let maxRealtime = 128_000
    /// milliseconds an app is asked to leave between its updates
    static let sendUpdateInterval = 10_000
    static let maxInfo = 1_000
    static let maxDocument = 200
    static let maxSummary = 500
    static let maxChatText = 16_000
    static let maxChatFile = 16 * 1024 * 1024
    static let maxAppFiles = 2_000
    static let maxAppBytes = 64 * 1024 * 1024
    /// after a no, an app's further questions are not asked for this long
    static let questionPause: Duration = .seconds(5)
    static let alertClosing: Duration = .milliseconds(600)

    static func isFile(mime: String, name: String) -> Bool {
        mime.lowercased() == Self.mime || name.lowercased().hasSuffix(".xdc")
    }

    /// without a thread there is no instance to run, so it is a file like any other
    static func isApp(_ attachment: TackyAttachment, in message: TackyMessage) -> Bool {
        !message.thread.isEmpty && attachment.unreadable.isEmpty && isFile(mime: attachment.mime, name: attachment.name)
    }

    static func chatKey(_ jid: String) -> String {
        jid.hasSuffix("?join") ? String(jid.dropLast(5)) : jid
    }

    /// 32 hex digits: the app's host, and its storage's name
    static func instance(account: String, chat: String, app: String) -> String {
        digest("\(account)|\(chatKey(chat))|\(app)")
    }

    static func digest(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
    }

    static func storeID(_ instance: String) -> UUID? {
        guard instance.count == 32 else { return nil }
        var text = instance
        for offset in [20, 16, 12, 8] {
            text.insert("-", at: text.index(text.startIndex, offsetBy: offset))
        }
        return UUID(uuidString: text)
    }

    static func cut(_ value: Any?, to limit: Int) -> String {
        guard let text = value as? String else { return "" }
        return text.utf16.count <= limit ? text : String(decoding: Array(text.utf16.prefix(limit)), as: UTF16.self)
    }

    /// what an app may ask to open; anything else is dropped
    static func link(_ value: Any?) -> URL? {
        guard let text = value as? String, let url = URL(string: text) else { return nil }
        return isLink(url) ? url : nil
    }

    static func isLink(_ url: URL) -> Bool {
        switch url.scheme?.lowercased() {
        case "http", "https": !(url.host ?? "").isEmpty
        case "mailto", "xmpp": true
        default: false
        }
    }

    /// the whole address is always shown, and a page on the web is said to be outside
    static func linkQuestion(_ url: URL) -> String {
        let address = url.absoluteString
        switch url.scheme?.lowercased() {
        case "mailto":
            return String(localized: "Webxdc.link.mail", defaultValue: "This opens \(address) in your mail app.")

        case "xmpp":
            return String(localized: "Webxdc.link.xmpp", defaultValue: "This opens \(address) in this app.")

        default:
            let host = url.host ?? ""
            return String(
                localized: "Webxdc.link.web",
                defaultValue: "This opens \(address) on \(host), an external website. It may compromise your privacy."
            )
        }
    }

    static func contentType(_ name: String) -> String {
        types[(name as NSString).pathExtension.lowercased()] ?? "application/octet-stream"
    }

    private static let types = [
        "html": "text/html; charset=utf-8", "htm": "text/html; charset=utf-8", "js": "text/javascript; charset=utf-8",
        "mjs": "text/javascript; charset=utf-8", "css": "text/css; charset=utf-8", "json": "application/json", "map": "application/json",
        "wasm": "application/wasm", "svg": "image/svg+xml", "png": "image/png", "jpg": "image/jpeg", "jpeg": "image/jpeg", "gif": "image/gif",
        "webp": "image/webp", "ico": "image/x-icon", "mp3": "audio/mpeg", "ogg": "audio/ogg", "oga": "audio/ogg", "opus": "audio/ogg",
        "wav": "audio/wav", "mp4": "video/mp4", "webm": "video/webm", "woff": "font/woff", "woff2": "font/woff2", "ttf": "font/ttf",
        "otf": "font/otf", "txt": "text/plain; charset=utf-8", "md": "text/markdown; charset=utf-8", "xml": "application/xml",
        "toml": "text/plain; charset=utf-8"
    ]
}

/// a burst of `size`, then one every `every`: stops an app's runaway loop
struct WebxdcBucket {
    let size: Double
    let every: Duration
    private var tokens: Double
    private var filledAt: ContinuousClock.Instant

    init(size: Double = 20, every: Duration = .seconds(1), now: ContinuousClock.Instant = .now) {
        self.size = size
        self.every = every
        tokens = size
        filledAt = now
    }

    mutating func take(now: ContinuousClock.Instant = .now) -> Bool {
        tokens = min(size, tokens + (now - filledAt) / every)
        filledAt = now
        guard tokens >= 1 else { return false }
        tokens -= 1
        return true
    }
}
