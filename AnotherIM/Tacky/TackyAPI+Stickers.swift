import Foundation

// XEP-0449 sticker packs (HANDBOOK §stickers): the account's own, kept on
// its PEP node so its other devices have them, the server's public
// catalogue, a pack previewed from a received sticker, and a sticker sent.
// The calls anotherim-js makes from `state/stickers.ts`, frame for frame.

extension TackyAPI {
    /// The packs the account holds, in the order they came.
    func stickerPacks(_ acc: String) async throws -> [TackyTypes.StickerPack] {
        try await backend.call(TackyWire.Stickers.packs(acc: acc))
    }

    /// The server's public packs (pubsub.<domain>); `refresh` reads past
    /// libtacky's copy.
    func stickerCatalogue(_ acc: String, refresh: Bool = false) async throws -> [TackyTypes.StickerPack] {
        try await backend.call(TackyWire.Stickers.catalogue(acc: acc, refresh: refresh ? true : nil))
    }

    /// The pack at a URI (a sticker row's `sticker_pack_uri`, or an https:
    /// document), for a look before it is added: neither kept nor published.
    func stickerFetchPack(_ acc: String, uri: String) async throws -> TackyTypes.StickerPack {
        try await backend.call(TackyWire.Stickers.fetchPack(acc: acc, uri: uri))
    }

    /// Add the pack at a URI to the account (and its other devices);
    /// answers its id. `<PacksChanged>` follows.
    @discardableResult
    func stickerImportPack(_ acc: String, uri: String) async throws -> String {
        try await backend.call(TackyWire.Stickers.importPack(acc: acc, uri: uri))
    }

    /// Take a pack off the account, on every device.
    func stickerRemovePack(_ acc: String, id: String) async throws {
        _ = try await backend.request(TackyWire.Stickers.removePack(acc: acc, id: id))
    }

    /// One picture at an https: URL into the account's own pack ("My
    /// stickers", made when it has none); answers the sticker's id.
    @discardableResult
    func stickerAdd(_ acc: String, url: String) async throws -> String {
        try await backend.call(TackyWire.Stickers.add(acc: acc, url: url))
    }

    /// One sticker out of a held pack, which is published again under a new
    /// id; answers that id. libtacky refuses a pack's last sticker.
    /// The answer is a `StickerRemoved`, or the bare id as anotherim-js
    /// also takes it.
    func stickerRemove(_ acc: String, packID: String, stickerID: String) async throws -> String {
        let reply = try await backend.request(TackyWire.Stickers.remove(acc: acc, packId: packID, stickerId: stickerID))
        if let id = reply.string { return id }
        return TackyTypes.StickerRemoved(fromWire: reply).packId
    }

    /// Send a sticker of a held pack to a chat or room; answers the row's
    /// stamp. `at` (microseconds) schedules it as `message schedule` would;
    /// `replyToTimestamp` makes it a XEP-0461 reply to that row, as
    /// `messageSend` does words (libtacky 1.2.22).
    @discardableResult
    func stickerSend(
        _ acc: String, jid: String, packID: String, stickerID: String,
        at: Int64? = nil, replyToTimestamp: Int64? = nil, silent: Bool = false
    ) async throws -> Int64 {
        try await backend.call(TackyWire.Stickers.send(
            acc: acc, jid: jid, packId: packID, stickerId: stickerID, at: at,
            replyToTs: replyToTimestamp, silent: silent ? true : nil
        ))
    }
}
