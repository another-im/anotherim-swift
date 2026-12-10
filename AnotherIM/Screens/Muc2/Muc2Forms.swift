import Foundation

// The view models of a room with channels' forms (anotherim-js views/mux.ts, mux-notify.ts): a
// channel's access, the room's settings and default rules, a channel's notifications, an invite link.
// Each reads what it shows, keeps the edits, and says the backend's refusal in `error`.

/// Who can see and write in a channel: one of four presets over the channel's overwrites
/// (`Muc2AccessPreset`), "custom" (nil) when the overwrites match none.
@MainActor
final class Muc2ChannelAccessModel: ObservableObject {
    /// nil until read
    @Published private(set) var have: TackyTypes.MuxOverwrites?
    @Published var picked: Muc2AccessPreset? {
        didSet { if picked == .hats, hat.isEmpty { hat = hats.first?.uri ?? "" } }
    }
    /// the hat of the `.hats` preset
    @Published var hat = ""
    /// the room's own hats, not the built-in ones
    @Published private(set) var hats: [TackyTypes.MuxHat] = []
    @Published private(set) var busy = false
    @Published var error: String?

    let owner: BareJID
    let room: String
    let channel: String
    private let api: @MainActor () -> TackyAPI?
    private var was: (preset: Muc2AccessPreset?, hat: String) = (nil, "")

    init(owner: BareJID, room: String, channel: String, api: @escaping @MainActor () -> TackyAPI?) {
        self.owner = owner
        self.room = room
        self.channel = channel
        self.api = api
    }

    /// whether the overwrites read were one of the presets
    var wasCustom: Bool { have != nil && was.preset == nil }

    var canSave: Bool {
        guard !busy, have != nil, let picked else { return false }
        if picked == .hats, hat.isEmpty { return false }
        return picked != was.preset || (picked == .hats && hat != was.hat)
    }

    func load() async {
        guard let api = api() else { return }
        do {
            let read = try await api.muc2Overwrites(owner.rawValue, channel: channel)
            have = read
            let found = Muc2AccessPreset.of(read.overwrites)
            picked = found?.preset
            hat = found?.hat ?? ""
            was = (found?.preset, found?.hat ?? "")
        } catch {
            self.error = ErrorText.message(error)
        }
        hats = ((try? await api.muc2Hats(owner.rawValue, room: room)) ?? []).filter { !Muc2Hat.isBuiltIn($0.uri) }
    }

    /// Write the preset over the overwrites read; true once done (nothing to change counts).
    func save() async -> Bool {
        guard let api = api(), let have, let picked else { return false }
        let entries = Muc2AccessPreset.change(from: have.overwrites, to: picked, hat: hat)
        guard !entries.isEmpty else { return true }
        busy = true
        error = nil
        defer { busy = false }
        do {
            _ = try await api.muc2SetOverwrites(owner.rawValue, channel: channel, overwrites: entries, version: have.version)
            return true
        } catch {
            self.error = ErrorText.message(error)
            return false
        }
    }
}

/// The room's own settings (manage-room) and its default notifications (manage-channels or
/// manage-room), each shown only where we may change it.
@MainActor
final class Muc2RoomSettingsModel: ObservableObject {
    @Published var name = ""
    @Published var about = ""
    @Published var listed = false
    /// `open`, `knock`, `invite` or `closed`
    @Published var joinModel = "invite"
    @Published var guests = false
    @Published private(set) var saving = false
    /// nil until read
    @Published private(set) var rules: TackyTypes.MuxDefaultSubscriptions?
    @Published private(set) var busy = false
    @Published var error: String?

    let store: Muc2Store
    let owner: BareJID
    let room: String
    private let api: @MainActor () -> TackyAPI?

    init(store: Muc2Store, owner: BareJID, room: String, api: @escaping @MainActor () -> TackyAPI?) {
        self.store = store
        self.owner = owner
        self.room = room
        self.api = api
        fill()
    }

    private var info: TackyTypes.MuxRoom? { store.room(owner, room) }
    private var abilities: Muc2Abilities { store.abilities(owner, room) }

    /// whether the room's own fields can be changed
    var editsRoom: Bool { abilities.can("manage-room") }
    /// whether the default rules can be changed
    var editsDefaults: Bool { abilities.editsDefaults }
    var canSave: Bool { !saving && !name.trimmingCharacters(in: .whitespaces).isEmpty }

    /// the room's own hats, for a rule's choice
    var ownHats: [TackyTypes.Hat] {
        (info?.hats ?? []).filter { !Muc2Hat.isBuiltIn($0.uri) }
    }

    /// guests may be let in only where the service has anonymous users
    var guestsAllowed: Bool {
        let domain = JIDText.domain(room)
        let policy = store.services(owner)?.first { $0.jid.lowercased() == domain }?.policy
        return !(policy?.anonymousUsers ?? "").isEmpty
    }

    /// the text channels' categories, for a rule's choice
    var categories: [String] {
        Set((store.channels(owner, room) ?? []).filter { ($0.kind ?? "text") == "text" }
            .compactMap { $0.category.flatMap { $0.isEmpty ? nil : $0 } }).sorted()
    }

    /// "Everyone · All channels"
    func ruleLabel(_ rule: TackyTypes.MuxDefaultRule) -> String {
        let channels = (rule.category ?? "").isEmpty
            ? String(localized: "Muc2.defaults.allChannels", defaultValue: "All channels")
            : rule.category ?? ""
        return "\(Muc2Hat.title(rule.hat, own: ownHats)) · \(channels)"
    }

    func fill() {
        name = info?.name ?? ""
        about = info?.description ?? ""
        listed = info?.public == true
        joinModel = Muc2DefaultRules.joinModels.contains(info?.joinModel ?? "") ? info?.joinModel ?? "invite" : "invite"
        guests = info?.guests == true
    }

    func loadRules() async {
        guard editsDefaults, let api = api() else { return }
        do {
            rules = try await api.muc2DefaultRules(owner.rawValue, room: room)
        } catch {
            self.error = ErrorText.message(error)
        }
    }

    /// Set a rule's level, add one, or take one away: the whole list goes, at the version read.
    func setRule(_ rule: TackyTypes.MuxDefaultRule) async {
        await saveRules(Muc2DefaultRules.with(rules?.rules ?? [], rule))
    }

    func removeRule(at index: Int) async {
        await saveRules((rules?.rules ?? []).enumerated().filter { $0.offset != index }.map(\.element))
    }

    private func saveRules(_ list: [TackyTypes.MuxDefaultRule]) async {
        guard let api = api(), let version = rules?.version else { return }
        busy = true
        error = nil
        defer { busy = false }
        do {
            rules = try await api.muc2SetDefaultRules(owner.rawValue, room: room, rules: list, version: version)
        } catch {
            self.error = ErrorText.message(error)
            // someone else's change may have come first
            await loadRules()
        }
    }

    /// Send what changed of the room's fields; true once done (nothing changed counts).
    func save() async -> Bool {
        guard let api = api() else { return false }
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        let text = about.trimmingCharacters(in: .whitespacesAndNewlines)
        let changedName = trimmed != (info?.name ?? "") ? trimmed : nil
        let changedAbout = text != (info?.description ?? "") ? text : nil
        let changedListed = listed != (info?.public == true) ? listed : nil
        let changedModel = joinModel != (info?.joinModel ?? "") ? joinModel : nil
        let changedGuests = guests != (info?.guests == true) ? guests : nil
        guard changedName != nil || changedAbout != nil || changedListed != nil || changedModel != nil || changedGuests != nil else {
            return true
        }
        saving = true
        error = nil
        defer { saving = false }
        do {
            try await api.muc2UpdateRoom(
                owner.rawValue, room: room, name: changedName, description: changedAbout,
                isPublic: changedListed, joinModel: changedModel, guests: changedGuests
            )
            _ = await store.refreshRoom(owner, room)
            return true
        } catch {
            self.error = ErrorText.message(error)
            return false
        }
    }
}

/// What of a channel reaches us while away: all messages, mentions or nothing, our own choice or the
/// room's default (and for which hat). The service's delivery, not the app's mute.
@MainActor
final class Muc2ChannelNotifyModel: ObservableObject {
    @Published private(set) var row: TackyTypes.MuxSubscription?
    @Published private(set) var loaded = false
    @Published private(set) var busy = false
    @Published var error: String?

    let owner: BareJID
    let room: String
    let channel: String
    private let api: @MainActor () -> TackyAPI?

    init(owner: BareJID, room: String, channel: String, api: @escaping @MainActor () -> TackyAPI?) {
        self.owner = owner
        self.room = room
        self.channel = channel
        self.api = api
    }

    /// `all`, `mentions` or `none`
    var level: String { Muc2Level.shown(row?.level) }
    /// our own choice, which Reset to default takes back where the room has defaults
    var isOwnChoice: Bool { row?.origin == "explicit" }

    /// where the level comes from: "Your choice", "Default for <hat>", "Default"
    var source: String {
        guard loaded else { return String(localized: "Muc2.notify.loading", defaultValue: "Loading…") }
        guard let row, row.origin == "explicit" else {
            if let hat = row?.hat, !hat.isEmpty {
                return String(localized: "Muc2.notify.defaultFor", defaultValue: "Default for \(Muc2Hat.title(hat))")
            }
            return String(localized: "Muc2.notify.default", defaultValue: "Default")
        }
        return String(localized: "Muc2.notify.yours", defaultValue: "Your choice")
    }

    func load() async {
        guard let api = api() else { return }
        do {
            take(try await api.muc2Subscriptions(owner.rawValue, room: room))
        } catch {
            loaded = true
            self.error = ErrorText.message(error)
        }
    }

    /// `all`, `mentions`, `none`, or `default` to go back to the room's rule
    func set(_ level: String) async {
        guard let api = api() else { return }
        busy = true
        error = nil
        defer { busy = false }
        do {
            take(try await api.muc2SetSubscription(owner.rawValue, room: room, channel: channel, level: level))
        } catch {
            self.error = ErrorText.message(error)
        }
    }

    private func take(_ rows: [TackyTypes.MuxSubscription]) {
        row = rows.first { $0.channel.lowercased() == channel.lowercased() }
        loaded = true
    }
}

/// An invite link to a room with channels: how long, how many uses, into the whole room or one
/// channel, as a member or (an owner's) as an admin, and a label; the links made before with Revoke.
/// The service's policy bounds the choices.
@MainActor
final class Muc2InviteFormModel: ObservableObject {
    /// The expiry choice with no term of ours: the service's longest, or ten years where it has none.
    nonisolated static let longest = -1
    nonisolated static let tenYears = 315_360_000
    nonisolated static let expiries = [3600, 86_400, 604_800, 2_592_000]
    nonisolated static let useCounts = [0, 1, 5, 25]

    @Published var expire = 604_800
    @Published var uses = 0
    /// "" for the whole room
    @Published var channel = ""
    @Published var admin = false
    @Published var label = ""
    /// the link just made
    @Published private(set) var made: TackyTypes.MuxInvite?
    /// nil until read
    @Published private(set) var links: [TackyTypes.MuxInvite]?
    @Published private(set) var revoking: Set<String> = []
    @Published private(set) var busy = false
    @Published var error: String?

    let store: Muc2Store
    let owner: BareJID
    let room: String

    init(store: Muc2Store, owner: BareJID, room: String) {
        self.store = store
        self.owner = owner
        self.room = room
    }

    private var policy: TackyTypes.MuxPolicy? { store.policy(owner, room: room) }

    var expiryChoices: [Int] {
        let maxLife = policy?.inviteMaxLifetime ?? 0
        return Self.expiries.filter { maxLife == 0 || $0 < maxLife } + [Self.longest]
    }

    var useChoices: [Int] { Self.uses(policy?.inviteMaxUses ?? 0) }

    /// the text channels a link may lead into, the lobby left out
    var channels: [TackyTypes.MuxChannel] {
        (store.channels(owner, room) ?? []).filter {
            ($0.kind ?? "text") == "text" && RoomAddress.room($0.jid).lowercased() != RoomAddress.room(room).lowercased()
        }
    }

    /// only an owner makes admin links
    var mayMakeAdmins: Bool { store.isOwner(owner, room) }

    func expiryTitle(_ seconds: Int) -> String {
        Self.expiryTitle(seconds, maxLife: policy?.inviteMaxLifetime ?? 0)
    }

    func loadLinks() async {
        links = (try? await store.liveInvites(owner, room: room)) ?? []
    }

    func make() async {
        let maxLife = policy?.inviteMaxLifetime ?? 0
        let lifetime = expire == Self.longest ? (maxLife > 0 ? maxLife : Self.tenYears) : expire
        let count = useChoices.contains(uses) ? uses : useChoices[0]
        busy = true
        error = nil
        defer { busy = false }
        do {
            made = try await store.invite(
                owner, room: room, channel: channel, expire: lifetime, uses: count, admin: admin,
                label: label.trimmingCharacters(in: .whitespacesAndNewlines)
            )
        } catch {
            self.error = ErrorText.message(error)
        }
    }

    func revoke(_ id: String) async {
        guard !id.isEmpty else { return }
        revoking.insert(id)
        defer { revoking.remove(id) }
        do {
            try await store.revokeInvite(owner, room: room, id: id)
            links?.removeAll { $0.id == id }
        } catch {
            self.error = ErrorText.message(error)
        }
    }

    nonisolated static func uses(_ maxUses: Int) -> [Int] {
        let allowed = useCounts.filter { maxUses == 0 || ($0 > 0 && $0 <= maxUses) }
        return allowed.isEmpty ? [1] : allowed
    }

    nonisolated static func expiryTitle(_ seconds: Int, maxLife: Int) -> String {
        guard seconds == longest else {
            return Duration.seconds(seconds).formatted(.units(allowed: [.days, .hours], width: .wide))
        }
        return maxLife > 0
            ? String(localized: "Muc2.invite.longest", defaultValue: "Longest allowed")
            : String(localized: "Muc2.invite.never", defaultValue: "Never")
    }

    /// "2 of 5 used · until 3 Dec", or "4 uses".
    nonisolated static func usage(_ link: TackyTypes.MuxInvite) -> String {
        let used = link.uses ?? 0
        var text = link.usesLeft.map {
            String(localized: "Muc2.invite.usedOf", defaultValue: "\(used) of \(used + $0) used")
        } ?? String(localized: "Muc2.invite.used", defaultValue: "\(used) uses")
        if let expire = link.expire, expire > 0 {
            let when = dateFromMicroseconds(expire).formatted(date: .abbreviated, time: .shortened)
            text += " · " + String(localized: "Muc2.invite.until", defaultValue: "until \(when)")
        }
        return text
    }
}

/// A voice channel's own chat (mux-voice-0 §12), for a channel whose #info says `chat`: its JID is a
/// room too, opened as a text channel's (`Muc2Store.openChannel`), in the call or not.
enum Muc2VoiceChat {
    static func offered(_ info: TackyTypes.MuxVoiceInfo?) -> Bool {
        info?.chat == true
    }

    static var title: String { String(localized: "Muc2.voice.chat", defaultValue: "Chat") }
    static var hint: String { String(localized: "Muc2.voice.chat.hint", defaultValue: "Opens the voice channel's chat") }
}
