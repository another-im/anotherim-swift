import Foundation

// The content cards' side of the backend: link previews (XEP-0511, the
// `linkmeta` module and `message send`'s `link_preview`) and the setting
// that governs them, in TackyAPI's style.

/// The installation setting `link_previews` (libtacky 1.1.6): `never` shows
/// and sends none, `sender` (unset, or any other word) shows the previews
/// others attached and makes none of ours, `always` also attaches one to
/// what we send, fetched by this device.
enum TackyLinkPreviewSetting: String, CaseIterable, Sendable {
    case never
    case sender
    case always

    static let settingKey = "link_previews"

    init(setting: String) {
        self = TackyLinkPreviewSetting(rawValue: setting) ?? .sender
    }
}

/// How the composer's words go: with no sound at the other end, hidden as a spoiler.
struct ChatSendOptions: Equatable, Sendable {
    var silent = false
    /// a spoiler's hint, "" for none; nil sends the words as they are
    var spoiler: String?
}

extension TackyAPI {
    /// `message send` with the composer's say on the link preview: `false`
    /// sends the words with none attached and nothing fetched (the chip's
    /// cross); `nil` leaves it to the setting `link_previews`. Otherwise as
    /// `messageSend(_:chat:body:replyToID:mentions:silent:)`, with the composer's options: no sound at the other
    /// end, a XEP-0382 spoiler with its hint.
    @discardableResult
    func messageSend(
        _ acc: String,
        chat: String,
        body: String,
        replyToID: String? = nil,
        mentions: [TackyTypes.Mention] = [],
        options: ChatSendOptions = ChatSendOptions(),
        linkPreview: Bool?,
        clearsDraft: Bool = true
    ) async throws -> Int64 {
        let stamp = try await backend.call(TackyWire.Message.send(
            acc: acc, body: body, chat: chat, linkPreview: linkPreview,
            mentions: mentions.isEmpty ? nil : mentions, replyToId: replyToID, silent: options.silent ? true : nil,
            spoiler: options.spoiler == nil ? nil : true, spoilerHint: options.spoiler.flatMap { $0.isEmpty ? nil : $0 }
        ))
        if clearsDraft { await clearDraftAfterSend(acc, chat: chat) }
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
