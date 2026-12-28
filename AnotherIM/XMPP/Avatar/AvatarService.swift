import Foundation
import SwiftUI
import UIKit

/// The avatar layer: the Qt client's `AvatarController` and the JS client's
/// `state/avatars.ts`, rule for rule (porting guide I1).
///
/// The first time a view asks for an (account, JID) pair, `avatar visible`
/// goes out once; hashes then arrive only as `avatar Update {jid, hash}`,
/// an empty hash meaning removed. The bytes are content-addressed: fetched
/// once per hash with `avatar data`, kept on disk under
/// `<application support>/avatars/<hash>`, and shared by every pair that
/// names the hash. A view that draws the pair (`watch`) holds the mark
/// while it is on screen: when the last one goes, `avatar invisible` goes
/// out and the backend stops keeping that picture fresh. A screen that
/// only `request`s keeps it until the backend goes away or the store locks
/// (`removeAll`), and the next `request` places it again.
///
/// The bytes are someone else's: decoded off the main actor by
/// `PeerImageDecoder`, at most `decodedPixelSize` a side, a picture
/// declaring more than `.small` allows refused. Decoded pictures live in
/// an NSCache with a cost limit, emptied on a memory warning; a pair's
/// slot holds its own only while a view draws it.
///
/// Publishing (A2): centre-crop to 128×128, PNG, `avatar publish`; the new
/// picture arriving as an `Update` is the confirmation. `avatar Progress`
/// is a status line per account (`progressMessages`).
///
/// Observed per pair, as web's `avatars.ts` notifies per (account, JID):
/// a view that draws one picture observes that pair's `AvatarSlot`
/// (`PeerAvatarView`), so an `Update` redraws the views of its pair and no
/// other -- every chat list row observed the whole service and was drawn
/// again for every picture of a catch-up. The service itself still tells
/// its own observers once per turn that something changed (the screens
/// that read `iconType(for:account:)` of one or two pairs).
@MainActor
final class AvatarService: ObservableObject {
    /// The edge of a published picture, as `QImageAvatarEncoder::kEdge`.
    static let publishEdge = 128
    /// The longest side an avatar is decoded at: the largest one drawn
    /// (a profile's, 112 pt) at 2x and some.
    nonisolated static let decodedPixelSize = 240
    /// The longest side a picked picture is read at, before it is cropped
    /// to what is published (`publishEdge`, a room's 512 px).
    nonisolated static let sourcePixelSize = 1024

    fileprivate struct Key: Hashable, Sendable {
        let account: BareJID
        let jid: BareJID
    }

    private var hashes: [Key: String] = [:]
    /// The pairs a view observes, made on first ask and kept: a view holds
    /// its slot, so a slot is never replaced, only refilled.
    private var slots: [Key: AvatarSlot] = [:]
    /// The coarse `objectWillChange` for the whole service is sent once per turn.
    private var changeAnnounced = false
    @Published private var updatingAccounts = Set<BareJID>()
    @Published private(set) var progressMessages: [BareJID: String] = [:]

    private let runtime: XMPPRuntime?
    private let logger: AppLogger
    private var eventTask: Task<Void, Never>?
    private var visible = Set<Key>()
    /// How many views draw each pair (`watch`); a pair in no view is withdrawn.
    private var holds: [Key: Int] = [:]
    /// The pairs a screen asked for without drawing them through `watch`:
    /// kept marked whatever the views do.
    private var kept = Set<Key>()
    /// how long a pair no view draws stays marked, so a list scrolled back and forth sends nothing
    var invisibleGrace: Duration = .seconds(5)
    // NSCache locks inside; read and written on the main actor all the same.
    private let byHash: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.totalCostLimit = 32 * 1024 * 1024
        return cache
    }()
    private var fetches: [String: Task<UIImage?, Never>] = [:]
    private var memoryTask: Task<Void, Never>?

    init(runtime: XMPPRuntime?, logger: AppLogger) {
        self.runtime = runtime
        self.logger = logger
        memoryTask = Task { @MainActor [weak self] in
            for await _ in NotificationCenter.default.notifications(named: UIApplication.didReceiveMemoryWarningNotification) {
                self?.byHash.removeAllObjects()
            }
        }
    }

    deinit {
        eventTask?.cancel()
        memoryTask?.cancel()
        for task in fetches.values {
            task.cancel()
        }
    }

    /// Listen for `avatar Update` and `avatar Progress`; called once the
    /// backend runs (`AppEnvironment.bootstrap`).
    func start() {
        guard eventTask == nil, let runtime else { return }
        eventTask = Task { @MainActor [weak self] in
            let events = await runtime.events(where: AvatarService.wants)
            for await event in events {
                guard !Task.isCancelled, let self else { return }
                self.handle(event)
            }
        }
    }

    /// The kinds `handle` acts on, picked on the runtime.
    nonisolated static func wants(_ event: XMPPEvent) -> Bool {
        switch event.kind {
        case .avatarUpdate, .avatarProgress, .backendDead, .accountRemoved:
            return true

        default:
            return false
        }
    }

    // MARK: - Reading

    /// Place the `visible` mark for this pair and keep it. The picture, if
    /// there is one, arrives as an `Update` and the published properties change.
    func request(_ jid: BareJID, account: BareJID) async {
        let key = Key(account: account, jid: jid)
        kept.insert(key)
        await mark(key)
    }

    /// Place the mark while the calling task runs -- a view's `.task`, ended
    /// when the view goes -- and withdraw it (`avatar invisible`) when no
    /// other view draws the pair.
    func watch(_ jid: BareJID, account: BareJID) async {
        let key = Key(account: account, jid: jid)
        holds[key, default: 0] += 1
        if let slot = slots[key], slot.image == nil {
            slot.image = image(for: jid, account: account)
        }
        await mark(key)
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(3600))
        }
        await unhold(key)
    }

    /// Pictures are shown again (`profile_styles` back on): libtacky forgot the marks with the pictures, so every
    /// pair drawn or kept is marked afresh.
    func markAgain() async {
        visible.removeAll()
        for key in Set(holds.keys).union(kept) {
            await mark(key)
        }
    }

    /// The pair's slot, to observe it alone (`PeerAvatarView`).
    func slot(for jid: BareJID, account: BareJID) -> AvatarSlot {
        let key = Key(account: account, jid: jid)
        if let slot = slots[key] { return slot }
        let slot = AvatarSlot(jid: jid, image: cachedImage(for: key), hasAvatar: hashes[key] != nil)
        slot.cached = { [weak self] in self?.cachedImage(for: key) }
        slots[key] = slot
        return slot
    }

    func iconType(for jid: BareJID, account: BareJID) -> SharedListRowIconType {
        guard let image = image(for: jid, account: account) else {
            return .charCircle(jid)
        }
        return .image(Image(uiImage: image), .clear)
    }

    /// The pair's picture: its slot's, else a decoded one; a picture the
    /// cache let go is fetched again (from the disk) and announced.
    func image(for jid: BareJID, account: BareJID) -> UIImage? {
        let key = Key(account: account, jid: jid)
        if let image = slots[key]?.image ?? cachedImage(for: key) { return image }
        if let hash = hashes[key] {
            ensureLoaded(hash: hash, account: account)
        }
        return nil
    }

    /// Whether a picture is on record: the hash is the truth, so the answer
    /// does not blink while the bytes are fetched.
    func hasAvatar(for jid: BareJID, account: BareJID) -> Bool {
        hashes[Key(account: account, jid: jid)] != nil
    }

    func isUpdating(_ account: BareJID) -> Bool {
        updatingAccounts.contains(account)
    }

    /// Ask the server again, ignoring the cached hash ("Refresh avatar").
    func refresh(_ jid: BareJID, account: BareJID) async {
        guard let runtime else { return }
        visible.insert(Key(account: account, jid: jid))
        await runtime.api.avatarRefresh(account.rawValue, jid: jid.rawValue)
    }

    // MARK: - Publishing (own picture)

    /// Centre-crop to 128×128, encode as PNG and publish (XEP-0084). The
    /// new picture arrives as an ordinary `Update`; there is no other
    /// confirmation.
    func publishAvatar(_ image: UIImage, account: BareJID) async throws {
        guard let runtime else { throw XMPPError.notRunning }
        guard updatingAccounts.insert(account).inserted else {
            throw XMPPError(.internalError, "An avatar update is already running.")
        }
        defer { updatingAccounts.remove(account) }

        guard let png = Self.encode(image, edge: Self.publishEdge) else {
            throw XMPPError.invalidArgument("The picture could not be read.")
        }
        progressMessages.removeValue(forKey: account)
        await request(account, account: account)
        do {
            try await runtime.api.avatarPublish(
                account.rawValue,
                data: png,
                width: Self.publishEdge,
                height: Self.publishEdge
            )
        } catch {
            throw XMPPError.from(error)
        }
        progressMessages.removeValue(forKey: account)
    }

    /// Unpublish the account's picture. The `Update` with an empty hash follows.
    func clearAvatar(account: BareJID) async throws {
        guard let runtime else { throw XMPPError.notRunning }
        guard updatingAccounts.insert(account).inserted else {
            throw XMPPError(.internalError, "An avatar update is already running.")
        }
        defer { updatingAccounts.remove(account) }

        do {
            try await runtime.api.avatarDisable(account.rawValue)
        } catch {
            throw XMPPError.from(error)
        }
        let key = Key(account: account, jid: account)
        setHash(nil, for: key)
        setImage(nil, for: key)
        progressMessages.removeValue(forKey: account)
    }

    /// A picked picture, read at no more than `sourcePixelSize` a side: a
    /// 48 MP photo is not decoded whole to be cropped to 128 px.
    nonisolated static func sourceImage(_ data: Data) -> UIImage? {
        PeerImageDecoder.image(from: data, maxPixelSize: sourcePixelSize, limit: .picture)
    }

    /// The bytes a photo picker hands over; the same as `publishAvatar`.
    func publish(_ sourceData: Data, account: BareJID) async throws {
        guard let image = await Task.detached(operation: { Self.sourceImage(sourceData) }).value else {
            throw XMPPError.invalidArgument("The picture could not be read.")
        }
        try await publishAvatar(image, account: account)
    }

    func clear(account: BareJID) async throws {
        try await clearAvatar(account: account)
    }

    // MARK: - Forgetting

    func removeAccount(_ account: BareJID) {
        visible = visible.filter { $0.account != account }
        kept = kept.filter { $0.account != account }
        for key in Set(hashes.keys).union(slots.keys) where key.account == account {
            setHash(nil, for: key)
            setImage(nil, for: key)
        }
        updatingAccounts.remove(account)
        progressMessages.removeValue(forKey: account)
    }

    /// The store locked or the backend went away: forget the marks (the
    /// next `request` places them again) and the pictures.
    func removeAll() {
        for task in fetches.values {
            task.cancel()
        }
        fetches.removeAll()
        visible.removeAll()
        kept.removeAll()
        for key in Set(hashes.keys).union(slots.keys) {
            setHash(nil, for: key)
            setImage(nil, for: key)
        }
        byHash.removeAllObjects()
        updatingAccounts.removeAll()
        progressMessages.removeAll()
    }

    /// The network the pair's chat goes through, for the picture's badge or the mark before the name.
    func network(of jid: BareJID, account: BareJID) async -> ChatNetwork? {
        guard let runtime else { return nil }
        return await GatewayDomains.shared.network(of: jid.rawValue, acc: account.rawValue, api: runtime.api)
    }
}

// MARK: - Events
private extension AvatarService {
    func handle(_ event: XMPPEvent) {
        switch event.kind {
        case .avatarUpdate(let jidText, let hash):
            guard let account = event.account, let jid = try? BareJID(chat: jidText) else { return }
            let key = Key(account: account, jid: jid)
            if hash.isEmpty {
                setHash(nil, for: key)
                setImage(nil, for: key)
                return
            }
            setHash(hash, for: key)
            if let image = byHash.object(forKey: hash as NSString) {
                setImage(image, for: key)
            } else {
                // The old picture stays on screen until the new bytes are here.
                ensureLoaded(hash: hash, account: account)
            }

        case .avatarProgress(let message):
            guard let account = event.account else { return }
            if message.isEmpty {
                progressMessages.removeValue(forKey: account)
            } else {
                progressMessages[account] = message
            }

        case .backendDead:
            visible.removeAll()

        case .accountRemoved:
            if let account = event.account {
                removeAccount(account)
            }

        default:
            break
        }
    }

    /// Place the `visible` mark once.
    func mark(_ key: Key) async {
        guard let runtime, visible.insert(key).inserted else { return }
        await runtime.api.avatarVisible(key.account.rawValue, jid: key.jid.rawValue)
    }

    /// A view drawing the pair went; the last one withdraws the mark (unless
    /// a screen keeps it) and lets the slot's picture go to the cache alone.
    func unhold(_ key: Key) async {
        let count = (holds[key] ?? 1) - 1
        guard count <= 0 else {
            holds[key] = count
            return
        }
        holds.removeValue(forKey: key)
        slots[key]?.image = nil
        guard !kept.contains(key), visible.contains(key) else { return }
        let grace = invisibleGrace
        Task { [weak self] in
            try? await Task.sleep(for: grace)
            await self?.withdraw(key)
        }
    }

    private func withdraw(_ key: Key) async {
        guard holds[key] == nil, !kept.contains(key), visible.remove(key) != nil, let runtime else { return }
        await runtime.api.avatarInvisible(key.account.rawValue, jid: key.jid.rawValue)
    }

    /// A decoded picture for the pair's hash, if the cache still has it.
    func cachedImage(for key: Key) -> UIImage? {
        hashes[key].flatMap { byHash.object(forKey: $0 as NSString) }
    }

    /// Fetch the bytes for a hash once -- the disk cache first, then
    /// `avatar data` -- and decode them, off the main actor.
    func ensureLoaded(hash: String, account: BareJID) {
        guard byHash.object(forKey: hash as NSString) == nil, fetches[hash] == nil, let runtime else { return }
        let logger = logger
        let task = Task.detached(priority: .utility) { () -> UIImage? in
            var data = Self.readCache(hash: hash)
            if data == nil {
                do {
                    let fetched = try await runtime.api.avatarData(account.rawValue, hash: hash)
                    // Empty bytes mean the avatar went away mid-fetch; the Update
                    // saying so is on its way. Do not cache the absence.
                    guard !fetched.isEmpty else { return nil }
                    Self.writeCache(hash: hash, data: fetched)
                    data = fetched
                } catch {
                    logger.log("[avatar]", .warn, "avatar data failed", ["hash": hash], error: error)
                    return nil
                }
            }
            guard let data else { return nil }
            guard let image = PeerImageDecoder.image(from: data, maxPixelSize: Self.decodedPixelSize, limit: .small) else {
                logger.log("[avatar]", .warn, "undecodable avatar", ["hash": hash, "type": Self.sniff(data), "bytes": String(data.count)])
                return nil
            }
            return image
        }
        fetches[hash] = task
        Task { @MainActor [weak self] in
            let image = await task.value
            guard let self, !Task.isCancelled else { return }
            self.finishFetch(hash: hash, image: image)
        }
    }

    func finishFetch(hash: String, image: UIImage?) {
        fetches.removeValue(forKey: hash)
        guard let image else { return }
        byHash.setObject(image, forKey: hash as NSString, cost: PeerImageDecoder.cost(of: image))
        for (key, wanted) in hashes where wanted == hash {
            setImage(image, for: key)
        }
    }

    /// The pair's picture, to its slot while a view draws it, and the coarse
    /// signal; a pair nobody draws finds it in the cache.
    func setImage(_ image: UIImage?, for key: Key) {
        announceChange()
        let drawn = holds[key] != nil || kept.contains(key)
        guard let slot = slots[key], image == nil || drawn, slot.image !== image else { return }
        slot.image = image
    }

    func setHash(_ hash: String?, for key: Key) {
        guard hashes[key] != hash else { return }
        announceChange()
        hashes[key] = hash
        slots[key]?.hasAvatar = hash != nil
    }

    /// `objectWillChange` once for every change made in this turn: a
    /// burst of `Update`s redraws a screen that observes the service once.
    func announceChange() {
        guard !changeAnnounced else { return }
        changeAnnounced = true
        objectWillChange.send()
        Task { @MainActor [weak self] in
            self?.changeAnnounced = false
        }
    }
}

/// One (account, JID)'s picture, for the view that draws it: published
/// only when that pair's picture changes (`AvatarService.slot`).
@MainActor
final class AvatarSlot: ObservableObject {
    let jid: BareJID
    /// Held while a view draws the pair (`AvatarService.watch`).
    @Published fileprivate(set) var image: UIImage?
    /// Whether a picture is on record (its hash), even while its bytes are fetched.
    @Published fileprivate(set) var hasAvatar: Bool
    /// The service's decoded picture for the pair, while the slot holds none.
    fileprivate var cached: () -> UIImage? = { nil }

    fileprivate init(jid: BareJID, image: UIImage?, hasAvatar: Bool) {
        self.jid = jid
        self.image = image
        self.hasAvatar = hasAvatar
    }

    /// As `AvatarService.iconType(for:account:)` answers for the pair.
    var iconType: SharedListRowIconType {
        guard let image = image ?? cached() else { return .charCircle(jid) }
        return .image(Image(uiImage: image), .clear)
    }
}

/// A contact's or a room's picture that observes its own pair alone
/// (`AvatarSlot`) and holds the pair's `visible` mark while it is on
/// screen: `SharedAvatarView` with `avatars.iconType(for:account:)` and
/// `.task { await avatars.watch(...) }`, without redrawing for every other
/// picture that arrives.
struct PeerAvatarView: View {
    let avatars: AvatarService
    @ObservedObject private var slot: AvatarSlot
    let account: BareJID
    let iconSize: SharedListRowIconSize
    let letterSource: String?
    let isRoom: Bool
    /// off where the network stands beside the name (the chat list)
    let showsNetwork: Bool
    @State private var network: ChatNetwork?

    init(
        avatars: AvatarService, jid: BareJID, account: BareJID, iconSize: SharedListRowIconSize, letterSource: String? = nil, isRoom: Bool = false,
        showsNetwork: Bool = true
    ) {
        self.avatars = avatars
        _slot = ObservedObject(wrappedValue: avatars.slot(for: jid, account: account))
        self.account = account
        self.iconSize = iconSize
        self.letterSource = letterSource
        self.isRoom = isRoom
        self.showsNetwork = showsNetwork
        _network = State(initialValue: !showsNetwork ? nil : GatewayDomains.shared.knownNetwork(of: jid.rawValue, acc: account.rawValue))
    }

    var body: some View {
        let pair = "\(account.rawValue)|\(slot.jid.rawValue)"
        SharedAvatarView(iconType: slot.iconType, iconSize: iconSize, letterSource: letterSource)
            .overlay(alignment: .topLeading) {
                // a message's author is too small a picture to carry it
                if let network, iconSize != .extraSmall {
                    SharedNetworkBadge(network: network, side: SharedStyle.Fonts.element(iconSize.size), isRoom: isRoom)
                }
            }
            .task(id: pair) {
                await avatars.watch(slot.jid, account: account)
            }
            .task(id: pair) {
                guard showsNetwork else { return }
                network = await avatars.network(of: slot.jid, account: account)
            }
    }
}

// MARK: - Encoding and the disk cache
private extension AvatarService {
    /// The published shape: a centre crop scaled to `edge` × `edge`, PNG,
    /// drawn with the picture's orientation applied.
    static func encode(_ image: UIImage, edge: Int) -> Data? {
        let width = image.size.width
        let height = image.size.height
        let side = min(width, height)
        guard side > 0, edge > 0 else { return nil }

        let scale = CGFloat(edge) / side
        let origin = CGPoint(x: (width - side) / 2, y: (height - side) / 2)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        format.preferredRange = .standard
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: edge, height: edge), format: format)
        let output = renderer.image { _ in
            image.draw(in: CGRect(
                x: -origin.x * scale,
                y: -origin.y * scale,
                width: width * scale,
                height: height * scale
            ))
        }
        return output.pngData()
    }

    /// The image type by its magic, for the log when a decode fails; the
    /// bytes are whatever was published, never resized (I1).
    nonisolated static func sniff(_ data: Data) -> String {
        let head = [UInt8](data.prefix(12))
        if head.starts(with: [0x89, 0x50, 0x4E, 0x47]) { return "image/png" }
        if head.starts(with: [0xFF, 0xD8, 0xFF]) { return "image/jpeg" }
        if head.starts(with: [0x47, 0x49, 0x46, 0x38]) { return "image/gif" }
        if head.count >= 12, head.starts(with: [0x52, 0x49, 0x46, 0x46]), Array(head[8 ..< 12]) == [0x57, 0x45, 0x42, 0x50] {
            return "image/webp"
        }
        if head.starts(with: [0x3C, 0x73, 0x76, 0x67]) || head.starts(with: [0x3C, 0x3F, 0x78, 0x6D]) { return "image/svg+xml" }
        if head.count >= 12, Array(head[4 ..< 8]) == [0x66, 0x74, 0x79, 0x70] { return "image/heif" }
        return "application/octet-stream"
    }

    nonisolated static func cacheURL(hash: String) -> URL? {
        guard !hash.isEmpty, hash.count <= 128,
              hash.unicodeScalars.allSatisfy({ CharacterSet.alphanumerics.contains($0) || $0 == "-" || $0 == "_" || $0 == "." }),
              !hash.hasPrefix(".")
        else {
            return nil
        }
        guard let root = try? AppSharedPaths.applicationSupportURL() else { return nil }
        let directory = root.appendingPathComponent("avatars", isDirectory: true)
        if !FileManager.default.fileExists(atPath: directory.path) {
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try? AppSharedPaths.excludeFromBackup(directory)
        }
        return directory.appendingPathComponent(hash, isDirectory: false)
    }

    nonisolated static func readCache(hash: String) -> Data? {
        guard let url = cacheURL(hash: hash) else { return nil }
        guard let data = try? Data(contentsOf: url), !data.isEmpty else { return nil }
        return data
    }

    nonisolated static func writeCache(hash: String, data: Data) {
        guard let url = cacheURL(hash: hash) else { return }
        try? data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
}
