import Foundation

// MARK: - Apps in chats (libtacky's `webxdc`, XEP-0491)

/// why libtacky did not do it, read off its words
enum WebxdcRefusal: Equatable {
    /// the message is not the app its instance runs, or no longer is
    case noApp
    case notDownloaded
    /// libtacky let the archive go: described again, it reads on
    case notLoaded
    case tooLarge
    case notAnApp
    /// an update would leave the chat's encryption
    case encrypted

    init?(_ error: any Error) {
        guard let words = (error as? TackyError)?.backendMessage else { return nil }
        let marks: [(String, WebxdcRefusal)] = [
            (": no app:", .noApp), (": not downloaded:", .notDownloaded), (": not loaded:", .notLoaded), (": too large:", .tooLarge),
            (": not an app:", .notAnApp), ("would go in the clear", .encrypted)
        ]
        guard let found = marks.first(where: { words.contains($0.0) }) else { return nil }
        self = found.1
    }
}

extension TackyAPI {
    /// `id` is the message asked about: any but the one the instance runs is refused; `path` is the app's file, which
    /// libtacky does not hold itself
    func webxdcDescribe(_ acc: String, chat: String, app: String, id: String, path: String? = nil) async throws -> TackyTypes.WebxdcApp {
        try await backend.call(TackyWire.Webxdc.describe(acc: acc, appId: app, jid: chat, id: id, path: path))
    }

    /// one file of an app described before
    func webxdcFile(_ acc: String, chat: String, app: String, id: String, name: String) async throws -> Data {
        try await backend.call(TackyWire.Webxdc.file(acc: acc, appId: app, jid: chat, name: name, id: id))
    }

    func webxdcUpdates(_ acc: String, chat: String, app: String, since: Int) async throws -> [TackyTypes.WebxdcUpdate] {
        try await backend.call(TackyWire.Webxdc.updates(acc: acc, appId: app, jid: chat, since: since))
    }

    func webxdcSendUpdate(_ acc: String, chat: String, app: String, update: WebxdcOutgoing) async throws {
        _ = try await backend.call(TackyWire.Webxdc.sendUpdate(
            acc: acc, appId: app, jid: chat, document: update.document.isEmpty ? nil : update.document,
            info: update.info.isEmpty ? nil : update.info, payload: update.payload, summary: update.summary.isEmpty ? nil : update.summary
        ))
    }

    func webxdcSendRealtime(_ acc: String, chat: String, app: String, data: Data) async throws {
        _ = try await backend.call(TackyWire.Webxdc.sendRealtime(acc: acc, appId: app, data: data, jid: chat))
    }
}
