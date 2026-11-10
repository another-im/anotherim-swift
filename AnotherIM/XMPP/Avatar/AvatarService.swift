import Foundation
import SwiftUI
import UIKit

/// The avatar layer: the Qt client's `AvatarController` and the JS client's
/// `state/avatars.ts`, rule for rule (porting guide I1).
///
/// The first time a view asks for an (account, JID) pair, `avatar visible`
/// goes out once; hashes then arrive only as `avatar Update {jid, hash}`,
/// an empty hash meaning removed. The bytes are content-addressed: fetched
/// once per hash with `avatar data`, kept in memory and on disk under
/// `<application support>/avatars/<hash>`, and shared by every pair that
/// names the hash. `visible` is never withdrawn; the marks are forgotten
/// only when the backend goes away or the store locks (`removeAll`), and
/// the next `request` places them again.
///
/// Publishing (A2): centre-crop to 128×128, PNG, `avatar publish`; the new
/// picture arriving as an `Update` is the confirmation. `avatar Progress`
/// is a status line per account (`progressMessage(for:)`).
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

    fileprivate struct Key: Hashable, Sendable {
        let account: BareJID
        let jid: BareJID
    }

    private var images: [Key: UIImage] = [:]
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
    private var byHash: [String: UIImage] = [:]
    private var fetches: [String: Task<Data?, Never>] = [:]

    init(runtime: XMPPRuntime?, logger: AppLogger) {
        self.runtime = runtime
        self.logger = logger
    }

    deinit {
        eventTask?.cancel()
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

    /// Place the `visible` mark for this pair, once. The picture, if there is
    /// one, arrives as an `Update` and the published properties change.
    func request(_ jid: BareJID, account: BareJID) async {
        guard let runtime else { return }
        let key = Key(account: account, jid: jid)
        guard visible.insert(key).inserted else { return }
        await runtime.api.avatarVisible(account.rawValue, jid: jid.rawValue)
    }

    /// The pair's slot, to observe it alone (`PeerAvatarView`).
    func slot(for jid: BareJID, account: BareJID) -> AvatarSlot {
        let key = Key(account: account, jid: jid)
        if let slot = slots[key] { return slot }
        let slot = AvatarSlot(jid: jid, image: images[key], hasAvatar: hashes[key] != nil)
        slots[key] = slot
        return slot
    }

    func iconType(for jid: BareJID, account: BareJID) -> SharedListRowIconType {
        guard let image = images[Key(account: account, jid: jid)] else {
            return .charCircle(jid)
        }
        return .image(Image(uiImage: image), .clear)
    }

    func image(for jid: BareJID, account: BareJID) -> UIImage? {
        images[Key(account: account, jid: jid)]
    }

    /// Whether a picture is on record: the hash is the truth, so the answer
    /// does not blink while the bytes are fetched.
    func hasAvatar(for jid: BareJID, account: BareJID) -> Bool {
        hashes[Key(account: account, jid: jid)] != nil
    }

    func isUpdating(_ account: BareJID) -> Bool {
        updatingAccounts.contains(account)
    }

    /// The last `avatar Progress` line for the account, while a publish is out.
    func progressMessage(for account: BareJID) -> String? {
        progressMessages[account]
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

    /// The bytes a photo picker hands over; the same as `publishAvatar`.
    func publish(_ sourceData: Data, account: BareJID) async throws {
        guard let image = UIImage(data: sourceData) else {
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
        for key in Set(hashes.keys).union(images.keys) where key.account == account {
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
        for key in Set(hashes.keys).union(images.keys) {
            setHash(nil, for: key)
            setImage(nil, for: key)
        }
        byHash.removeAll()
        updatingAccounts.removeAll()
        progressMessages.removeAll()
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
            if let image = byHash[hash] {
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

    /// Fetch the bytes for a hash once: the disk cache first, then
    /// `avatar data`. Runs off the main actor; the decode happens here when
    /// it is back.
    func ensureLoaded(hash: String, account: BareJID) {
        guard byHash[hash] == nil, fetches[hash] == nil, let runtime else { return }
        let logger = logger
        let task = Task.detached(priority: .utility) { () -> Data? in
            if let cached = Self.readCache(hash: hash) {
                return cached
            }
            do {
                let data = try await runtime.api.avatarData(account.rawValue, hash: hash)
                // Empty bytes mean the avatar went away mid-fetch; the Update
                // saying so is on its way. Do not cache the absence.
                guard !data.isEmpty else { return nil }
                Self.writeCache(hash: hash, data: data)
                return data
            } catch {
                logger.log("[avatar]", .warn, "avatar data failed", ["hash": hash, "error": error.localizedDescription])
                return nil
            }
        }
        fetches[hash] = task
        Task { @MainActor [weak self] in
            let data = await task.value
            guard let self, !Task.isCancelled else { return }
            self.finishFetch(hash: hash, data: data)
        }
    }

    func finishFetch(hash: String, data: Data?) {
        fetches.removeValue(forKey: hash)
        guard let data else { return }
        guard let image = UIImage(data: data) else {
            logger.log("[avatar]", .warn, "undecodable avatar", ["hash": hash, "type": Self.sniff(data)])
            return
        }
        byHash[hash] = image
        for (key, wanted) in hashes where wanted == hash {
            setImage(image, for: key)
        }
    }

    /// The pair's picture, to its slot, and the coarse signal.
    func setImage(_ image: UIImage?, for key: Key) {
        guard images[key] !== image else { return }
        announceChange()
        images[key] = image
        slots[key]?.image = image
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
    @Published fileprivate(set) var image: UIImage?
    /// Whether a picture is on record (its hash), even while its bytes are fetched.
    @Published fileprivate(set) var hasAvatar: Bool

    fileprivate init(jid: BareJID, image: UIImage?, hasAvatar: Bool) {
        self.jid = jid
        self.image = image
        self.hasAvatar = hasAvatar
    }

    /// As `AvatarService.iconType(for:account:)` answers for the pair.
    var iconType: SharedListRowIconType {
        guard let image else { return .charCircle(jid) }
        return .image(Image(uiImage: image), .clear)
    }
}

/// A contact's or a room's picture that observes its own pair alone
/// (`AvatarSlot`) and places the pair's `visible` mark when it appears:
/// `SharedAvatarView` with `avatars.iconType(for:account:)` and
/// `.task { await avatars.request(...) }`, without redrawing for every other
/// picture that arrives.
struct PeerAvatarView: View {
    let avatars: AvatarService
    @ObservedObject private var slot: AvatarSlot
    let account: BareJID
    let iconSize: SharedListRowIconSize
    let letterSource: String?

    init(avatars: AvatarService, jid: BareJID, account: BareJID, iconSize: SharedListRowIconSize, letterSource: String? = nil) {
        self.avatars = avatars
        _slot = ObservedObject(wrappedValue: avatars.slot(for: jid, account: account))
        self.account = account
        self.iconSize = iconSize
        self.letterSource = letterSource
    }

    var body: some View {
        SharedAvatarView(iconType: slot.iconType, iconSize: iconSize, letterSource: letterSource)
            .task(id: "\(account.rawValue)|\(slot.jid.rawValue)") {
                await avatars.request(slot.jid, account: account)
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
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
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
