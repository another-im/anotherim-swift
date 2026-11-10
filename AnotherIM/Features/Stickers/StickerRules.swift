import Foundation

/// A sticker together with the held pack it is sent from (anotherim-js
/// `PackSticker`, state/stickers.ts).
struct PackSticker: Identifiable, Equatable, Sendable {
    let pack: TackyTypes.StickerPack
    let sticker: TackyTypes.Sticker

    var id: String { pack.id + "/" + sticker.id }
}

/// The picker's tabs: the clock (the stickers sent last), then one per pack.
enum StickerTab: Hashable, Sendable {
    case recent
    case pack(String)
}

/// One run of the picker's grid under its heading: a pack, the clock, or a
/// pack's matches for a search.
struct StickerSection: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let items: [PackSticker]
}

/// The rules the sticker screens draw by, kept apart from the views so they
/// are tested on their own; each follows anotherim-js (state/stickers.ts,
/// views/sticker-picker.ts, views/sticker-pack-sheet.ts).
enum StickerRules {
    /// The setting that keeps an account's recently sent stickers, under
    /// `sticker_recents.<acc>`: a JSON list of sticker ids (the file's hash,
    /// which outlives a pack's id changing), newest first. anotherim-js's
    /// key, so the two clients over one store share it.
    static func recentsKey(_ acc: String) -> String {
        "sticker_recents.\(acc)"
    }

    /// How many the clock tab keeps.
    static let recentsMax = 24

    /// A picture of a pack someone else published is fetched at most this
    /// big (anotherim-js caps it at 512 KiB: the audit of 2026-10-26).
    static let foreignPictureMaxBytes: Int64 = 512 * 1024

    /// The setting's ids; anything that is not a list of strings is none.
    static func recentIDs(fromSetting text: String) -> [String] {
        guard let data = text.data(using: .utf8),
              let list = try? JSONSerialization.jsonObject(with: data) as? [Any]
        else { return [] }
        return list.compactMap { $0 as? String }
    }

    /// The setting's text for a list of ids.
    static func settingText(recentIDs ids: [String]) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: ids),
              let text = String(data: data, encoding: .utf8)
        else { return "[]" }
        return text
    }

    /// `id` sent now: first, once, the list cut to `recentsMax`.
    static func remembering(_ id: String, in ids: [String]) -> [String] {
        Array(([id] + ids.filter { $0 != id }).prefix(recentsMax))
    }

    /// The recent ids the account still holds, each with the first pack
    /// that has it, newest first.
    static func recents(_ ids: [String], in packs: [TackyTypes.StickerPack]) -> [PackSticker] {
        ids.compactMap { id in
            for pack in packs {
                if let sticker = pack.stickers.first(where: { $0.id == id }) {
                    return PackSticker(pack: pack, sticker: sticker)
                }
            }
            return nil
        }
    }

    /// Whether a sticker's name or one of its suggestions holds `query`,
    /// case aside (Gajim's search); an empty query holds every one.
    static func matches(_ sticker: TackyTypes.Sticker, query: String) -> Bool {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return true }
        return ([sticker.name ?? ""] + (sticker.suggest ?? [])).contains {
            $0.localizedCaseInsensitiveContains(query)
        }
    }

    /// The tab shown: the one picked while it is there, else the clock when
    /// it has any, else the first pack; `nil` with nothing at all.
    static func shownTab(picked: StickerTab?, packs: [TackyTypes.StickerPack], hasRecents: Bool) -> StickerTab? {
        switch picked {
        case .recent where hasRecents:
            return .recent

        case .pack(let id) where packs.contains(where: { $0.id == id }):
            return .pack(id)

        default:
            if hasRecents { return .recent }
            return packs.first.map { .pack($0.id) }
        }
    }

    /// What the grid draws: with a search, every pack's matches under its
    /// name; else the tab's stickers.
    static func sections(
        packs: [TackyTypes.StickerPack],
        recents: [PackSticker],
        tab: StickerTab?,
        query: String,
        recentTitle: String
    ) -> [StickerSection] {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if !query.isEmpty {
            return packs.compactMap { pack in
                let items = pack.stickers.filter { matches($0, query: query) }.map { PackSticker(pack: pack, sticker: $0) }
                return items.isEmpty ? nil : StickerSection(id: pack.id, title: title(of: pack), items: items)
            }
        }
        switch tab {
        case .recent:
            return [StickerSection(id: "\nrecent", title: recentTitle, items: recents)]

        case .pack(let id):
            guard let pack = packs.first(where: { $0.id == id }) else { return [] }
            return [StickerSection(id: pack.id, title: title(of: pack), items: pack.stickers.map { PackSticker(pack: pack, sticker: $0) })]

        case nil:
            return []
        }
    }

    /// A pack's name, else its id.
    static func title(of pack: TackyTypes.StickerPack) -> String {
        pack.name.isEmpty ? pack.id : pack.name
    }

    /// The JID a pack's import URI names (`xmpp:JID?pubsub;...`): whose
    /// files its stickers are, which libtacky's autofetch rule judges;
    /// `""` when it names none.
    static func packOwner(_ uri: String?) -> String {
        guard let uri, uri.lowercased().hasPrefix("xmpp:") else { return "" }
        let rest = uri.dropFirst("xmpp:".count)
        let jid = rest.prefix { $0 != "?" && $0 != "#" }
        return String(jid).removingPercentEncoding ?? String(jid)
    }

    /// Whether the account holds the pack: by its own list once read (an
    /// import or a removal since the pack was fetched shows at once), else
    /// as libtacky marked it.
    static func holds(_ pack: TackyTypes.StickerPack, ownPacks: [TackyTypes.StickerPack]?) -> Bool {
        guard let ownPacks else { return pack.held ?? false }
        return ownPacks.contains { $0.id == pack.id }
    }

    /// Whether `url` is a picture one of the account's own packs names:
    /// fetched as the reader's own ask. Never decided by a pack's id, which
    /// is the publisher's word (anotherim-js `ownsUrl`, the audit of
    /// 2026-10-27, U1).
    static func ownsURL(_ url: String, ownPacks: [TackyTypes.StickerPack]) -> Bool {
        ownPacks.contains { pack in pack.stickers.contains { $0.url == url } }
    }

    /// Whether the picture can be drawn here: a still image. A sticker that
    /// moves (a video one, Telegram's Lottie `.tgs`) is never fetched, as in
    /// anotherim-js's 0.7 line.
    static func isStill(mime: String, url: String) -> Bool {
        let mime = mime.lowercased()
        if mime.hasPrefix("video/") || mime.contains("tgsticker") || mime.contains("lottie") { return false }
        if url.lowercased().hasSuffix(".tgs") { return false }
        return mime.isEmpty || mime.hasPrefix("image/")
    }
}
