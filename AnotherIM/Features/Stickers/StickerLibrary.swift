import Combine
import Foundation

/// One account's XEP-0449 sticker packs (libtacky's `stickers` module), as
/// anotherim-js's `Stickers` keeps them (state/stickers.ts): its own packs,
/// which the composer's picker draws and sends from, read on first use and
/// again on `stickers <PacksChanged>` (here or from another device) and on
/// every sign-in; the server's public catalogue, read once on first use and
/// again on a refresh; and the stickers it sent last (`sticker_recents.
/// <acc>`). Importing, removing and sending go to libtacky, which answers
/// a change with that event; the list is read on that event alone, not
/// again after each change as well. A read that fails leaves the list
/// empty and says why (`error`, `catalogueError`). Every list is kept with
/// its packs and stickers once each by id (`StickerRules.distinct`).
///
/// One per account for the app's life (`for(account:environment:)`), so
/// the picker opens on packs already read.
@MainActor
final class StickerLibrary: ObservableObject {
    /// The account's packs in import order; `nil` until the first read answers.
    @Published private(set) var packs: [TackyTypes.StickerPack]?
    @Published private(set) var error: String?
    /// The server's public packs; `nil` until the first read answers.
    @Published private(set) var catalogue: [TackyTypes.StickerPack]?
    @Published private(set) var catalogueError: String?
    @Published private(set) var isReadingCatalogue = false
    /// The stickers sent last, by id, newest first.
    @Published private(set) var recentIDs: [String] = []

    let account: String
    let pictures: StickerPictures
    private let runtime: @MainActor @Sendable () -> XMPPRuntime?
    /// The read under way, which a second `read()` waits on.
    private var reading: Task<Void, Never>?
    private var readAgain = false
    private var recentsRead = false
    private var eventsTask: Task<Void, Never>?

    init(account: String, runtime: @escaping @MainActor @Sendable () -> XMPPRuntime?) {
        self.account = account
        self.runtime = runtime
        pictures = StickerPictures(account: account) { await runtime() }
    }

    // MARK: - The app's libraries

    private static var libraries: [String: StickerLibrary] = [:]

    /// The account's library, made on first use and started on every use:
    /// one asked for before the runtime was up starts once it is.
    static func `for`(account: String, environment: AppEnvironment) -> StickerLibrary {
        let library = libraries[account] ?? StickerLibrary(account: account) { [weak environment] in
            try? environment?.xmppRuntime()
        }
        libraries[account] = library
        library.start()
        return library
    }

    // MARK: - Reading

    /// Listen and read: the packs, the recents. Calling it again is free
    /// once it has started; while there is no runtime it does nothing, and
    /// the next call tries again.
    func start() {
        guard eventsTask == nil, let runtime = runtime() else { return }
        let account = account
        eventsTask = Task { [weak self] in
            let events = await runtime.events { event in
                guard event.raw.acc == account || event.account?.rawValue == account else { return false }
                if event.raw.module == "stickers", event.raw.name == "PacksChanged" { return true }
                if case .connectionState(.ready) = event.kind { return true }
                return false
            }
            for await event in events {
                guard !Task.isCancelled, let self else { return }
                // On a sign-in the list is read again only when it was read.
                if case .connectionState = event.kind, self.packs == nil { continue }
                await self.read()
            }
        }
        Task { await read() }
        Task { await readRecents() }
    }

    /// Read the account's packs now. A read under way is followed by one
    /// more, and this returns once that has answered: what the caller asks
    /// next (a pack under its new id) is in the list.
    func read() async {
        if let reading {
            readAgain = true
            await reading.value
            return
        }
        guard let api = runtime()?.api else { return }
        let task = Task { await readUntilSettled(api) }
        reading = task
        await task.value
    }

    private func readUntilSettled(_ api: TackyAPI) async {
        repeat {
            readAgain = false
            do {
                packs = StickerRules.distinct(try await api.stickerPacks(account))
                error = nil
            } catch {
                if packs == nil { packs = [] }
                self.error = XMPPError.from(error).message
            }
        } while readAgain
        reading = nil
    }

    /// The public packs: once, or afresh past libtacky's copy (`refresh`).
    func readCatalogue(refresh: Bool = false) async {
        guard !isReadingCatalogue, refresh || catalogue == nil else { return }
        guard let api = runtime()?.api else { return }
        isReadingCatalogue = true
        defer { isReadingCatalogue = false }
        do {
            catalogue = StickerRules.distinct(try await api.stickerCatalogue(account, refresh: refresh))
            catalogueError = nil
        } catch {
            catalogue = catalogue ?? []
            catalogueError = XMPPError.from(error).message
        }
    }

    private func readRecents() async {
        guard !recentsRead, let api = runtime()?.api else { return }
        recentsRead = true
        let text = (try? await api.settingGet(StickerRules.recentsKey(account))) ?? ""
        // A sticker sent meanwhile is kept before what the setting said.
        recentIDs = recentIDs.reduce(StickerRules.recentIDs(fromSetting: text)) { list, id in
            StickerRules.remembering(id, in: list)
        }
    }

    // MARK: - What the screens ask

    /// The recent stickers the account still holds, each with its pack.
    var recents: [PackSticker] {
        StickerRules.recents(recentIDs, in: packs ?? [])
    }

    /// Whether the account holds `pack`.
    func holds(_ pack: TackyTypes.StickerPack) -> Bool {
        StickerRules.holds(pack, ownPacks: packs)
    }

    /// The held pack under `id`, as the list has it now.
    func pack(id: String) -> TackyTypes.StickerPack? {
        packs?.first { $0.id == id }
    }

    /// Send a sticker to a chat or room, and keep it among the recent ones;
    /// `replyToTimestamp` makes it a reply to that row.
    func send(_ item: PackSticker, to jid: String, at: Int64? = nil, replyToTimestamp: Int64? = nil) async throws {
        guard let api = runtime()?.api else { throw XMPPError.notRunning }
        remember(item.sticker.id)
        try await api.stickerSend(
            account, jid: jid, packID: item.pack.id, stickerID: item.sticker.id, at: at, replyToTimestamp: replyToTimestamp
        )
    }

    /// The pack at a URI, for a look before it is added.
    func fetchPack(uri: String) async throws -> TackyTypes.StickerPack {
        guard let api = runtime()?.api else { throw XMPPError.notRunning }
        return StickerRules.distinct(try await api.stickerFetchPack(account, uri: uri))
    }

    /// A pack by its xmpp: or https: URI; the list follows on `<PacksChanged>`.
    func importPack(uri: String) async throws {
        guard let api = runtime()?.api else { throw XMPPError.notRunning }
        try await api.stickerImportPack(account, uri: uri)
    }

    /// libtacky forgets the pack here even when the server refused, and
    /// says so with `<PacksChanged>` either way.
    func removePack(id: String) async throws {
        guard let api = runtime()?.api else { throw XMPPError.notRunning }
        try await api.stickerRemovePack(account, id: id)
    }

    /// One sticker out of a held pack; answers the pack's new id, which the
    /// list has once `<PacksChanged>` is read (a page shows the pack under
    /// its old id till then).
    func removeSticker(_ sticker: TackyTypes.Sticker, from pack: TackyTypes.StickerPack) async throws -> String {
        guard let api = runtime()?.api else { throw XMPPError.notRunning }
        let newID = try await api.stickerRemove(account, packID: pack.id, stickerID: sticker.id)
        return newID.isEmpty ? pack.id : newID
    }

    /// One picture at an https: URL into the account's own pack.
    func save(url: String) async throws {
        guard let api = runtime()?.api else { throw XMPPError.notRunning }
        try await api.stickerAdd(account, url: url)
    }

    private func remember(_ id: String) {
        recentIDs = StickerRules.remembering(id, in: recentIDs)
        guard let api = runtime()?.api else { return }
        let key = StickerRules.recentsKey(account), text = StickerRules.settingText(recentIDs: recentIDs)
        Task { await api.settingSet(key, value: text) }
    }
}
