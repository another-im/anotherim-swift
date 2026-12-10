import Foundation

// The content cards' side of the backend: link previews (XEP-0511, the
// `linkmeta` module and `message send`'s `link_preview`) and the setting
// that governs them, in TackyAPI's style.

/// The installation setting `link_previews` (libtacky 1.1.6): `never` shows
/// and sends none, `sender` (unset, or any other word) shows the previews
/// others attached and makes none of ours, `always` also attaches one to
/// what we send, fetched by this device.
enum TackyLinkPreviewSetting: String, Sendable {
    case never
    case sender
    case always

    static let settingKey = "link_previews"

    init(setting: String) {
        self = TackyLinkPreviewSetting(rawValue: setting) ?? .sender
    }
}

extension TackyAPI {
    /// `message send` with the composer's say on the link preview: `false`
    /// sends the words with none attached and nothing fetched (the chip's
    /// cross); `nil` leaves it to the setting `link_previews`. Otherwise as
    /// `messageSend(_:chat:body:replyToID:mentions:silent:)`.
    @discardableResult
    func messageSend(
        _ acc: String,
        chat: String,
        body: String,
        replyToID: String? = nil,
        mentions: [TackyTypes.Mention] = [],
        silent: Bool = false,
        linkPreview: Bool?
    ) async throws -> Int64 {
        let stamp = try await backend.call(TackyWire.Message.send(
            acc: acc, body: body, chat: chat, linkPreview: linkPreview,
            mentions: mentions.isEmpty ? nil : mentions, replyToId: replyToID, silent: silent ? true : nil
        ))
        await clearDraftAfterSend(acc, chat: chat)
        return stamp
    }

    /// `linkmeta preview`: the preview libtacky would attach to a message
    /// with this https link, fetched now (the page sees our address, as
    /// opening the link would). Only while `link_previews` is `always`;
    /// the refusals and a page with nothing to show are thrown. A send of
    /// the link within ten minutes attaches this one without fetching again.
    func linkmetaPreview(_ acc: String, url: String) async throws -> TackyTypes.LinkMetadata {
        try await backend.call(TackyWire.Linkmeta.preview(acc: acc, url: url))
    }

    /// The setting `link_previews`, read as the backend reads it.
    func linkPreviewSetting() async -> TackyLinkPreviewSetting {
        TackyLinkPreviewSetting(setting: (try? await settingGet(TackyLinkPreviewSetting.settingKey)) ?? "")
    }
}
