import Foundation

/// One subject's OMEMO devices and what we make of each: the twin of the
/// Qt client's `OmemoDevicesModel` and the JS client's `state/omemo.ts`.
/// The subject is a contact, or the account itself -- then this device is
/// left out of the rows and its own fingerprint and id are shown apart.
///
/// There is one model per (owner, peer) pair, shared by the chat's security
/// sheet, the contact page's device list and the account page's own-device
/// list (`shared(env:owner:peer:)`); each view `attach`es while it is on
/// screen and the model listens to the backend as long as one of them is.
///
/// Trust writes are notifies, one per device, and each comes back as a
/// whole `omemo TrustList`, so the rows converge as those land rather than
/// being patched here. The encryption switch and blind trust are optimistic:
/// the switch follows the tap and `omemo Enabled` / `omemo BlindTrust`
/// confirm it. Everything is asked again when the account connects: the
/// OMEMO store is built with the session, so what was asked before came
/// back empty.
@MainActor
final class OMEMODevicesModel: ObservableObject {
    let owner: BareJID
    let peer: BareJID

    /// The rows to draw; for the account itself, without this device.
    @Published private(set) var devices: [OMEMODevice] = []
    /// Whether messages to `peer` are encrypted; `nil` until the backend said.
    @Published private(set) var isEnabled: Bool?
    /// Whether and why the chat is encrypted (`omemo chat_state`); nil until read, and for the account itself.
    @Published var chatState: TackyTypes.OmemoChatState?
    /// The chat's OMEMO mode (`omemo mode`); nil until read, and for the account itself.
    @Published var mode: TackyTypes.OmemoMode?
    /// The peer is a chat of its own, whose state and mode are read: off
    /// for a room's member, whose keys alone the room's window lists.
    private(set) var isChat = true
    /// "Blind trust new devices automatically" (BTBV), per account.
    @Published private(set) var blindTrust = false
    /// XEP-0450 automatic trust, per account; libtacky's default is on.
    @Published private(set) var autoTrust = true
    /// This device's key, hex; `""` until the account has an OMEMO identity
    /// (a new account's comes after its first connect: `omemo IdentityReady`).
    @Published private(set) var ownFingerprint = ""
    /// This device's OMEMO id; 0 until the account has an OMEMO identity.
    @Published private(set) var ownDeviceID = 0
    /// This device's label as the user set it; `""` when none.
    @Published private(set) var ownLabelRaw = ""
    @Published private(set) var connection: XMPPConnectionState = .stopped
    @Published private(set) var isLoading = false
    /// Why the backend could not be reached at all; reads that merely failed stay quiet.
    @Published var errorMessage: String?

    private let env: AppEnvironment
    /// Every row the backend sent, this device included.
    private var all: [OMEMODevice] = []
    private var rows: [OmemoTrustRow] = []
    /// the clients of the resources the devices wrote from, by bare jid then resource; one gone offline keeps its
    private var clients: [String: [String: DeviceClient]] = [:]
    private var readingClients = false
    private var attachedViews = 0
    private var eventsTask: Task<Void, Never>?
    /// Bumped by every refresh, so a reply to an older one is dropped.
    private(set) var epoch = 0

    init(env: AppEnvironment, owner: BareJID, peer: BareJID) {
        self.env = env
        self.owner = owner
        self.peer = peer
    }

    deinit {
        eventsTask?.cancel()
    }

    // MARK: - One per (owner, peer)

    private struct Key: Hashable {
        let owner: BareJID
        let peer: BareJID
    }

    private final class WeakBox {
        weak var model: OMEMODevicesModel?

        init(_ model: OMEMODevicesModel) {
            self.model = model
        }
    }

    @MainActor private static var registry: [Key: WeakBox] = [:]

    /// The model every view of this pair shares; a new one when none is alive.
    static func shared(env: AppEnvironment, owner: BareJID, peer: BareJID) -> OMEMODevicesModel {
        let key = Key(owner: owner, peer: peer)
        if let model = registry[key]?.model {
            return model
        }
        let model = OMEMODevicesModel(env: env, owner: owner, peer: peer)
        registry[key] = WeakBox(model)
        registry = registry.filter { $0.value.model != nil }
        return model
    }

    // MARK: - What the views read

    /// The account's own devices, rather than a contact's.
    var isOwn: Bool {
        owner == peer
    }

    /// This device's published name, or the client's name until one is set.
    var ownLabel: String {
        ownLabelRaw.isEmpty ? TackyConfiguration.clientName : ownLabelRaw
    }

    // MARK: - Lifecycle

    /// A view is on screen: listen, read everything, and ask the backend to
    /// repeat the trust list and the enabled state (`omemo pull`).
    func attach(asChat: Bool = true) async {
        attachedViews += 1
        isChat = asChat || isChat && attachedViews > 1
        guard let api = self.api() else { return }
        await startEventsIfNeeded()
        if !isOwn, isChat {
            // Their lists fetched ahead, so a contact never asked about gets a verdict.
            await api.omemoPrepareChat(owner.rawValue, jid: peer.rawValue)
        }
        await refresh()
        await api.omemoPull(owner.rawValue, jid: peer.rawValue)
    }

    /// The view left; the last one to leave stops the listening.
    func detach() {
        attachedViews = max(attachedViews - 1, 0)
        if attachedViews == 0 {
            eventsTask?.cancel()
            eventsTask = nil
        }
    }

    /// Ask for everything again. A read that failed leaves the last rows
    /// that did arrive, which is better than an empty list reading as
    /// "this peer has no keys".
    func refresh() async {
        guard let api = self.api() else { return }
        epoch += 1
        let current = epoch
        isLoading = true
        defer {
            if current == epoch { isLoading = false }
        }

        if let runtime = try? env.xmppRuntime() {
            connection = await runtime.state(for: owner)
        }

        if let rows = try? await api.omemoTrustList(owner.rawValue, jid: peer.rawValue), current == epoch {
            applyList(rows)
        }
        if let blind = try? await api.omemoBlindTrust(owner.rawValue), current == epoch {
            blindTrust = blind
        }
        if isOwn, let auto = try? await api.omemoAutoTrust(owner.rawValue), current == epoch {
            autoTrust = auto
        }
        if let fingerprint = try? await api.omemoOwnFingerprint(owner.rawValue), current == epoch {
            ownFingerprint = fingerprint
        }
        if let deviceID = try? await api.omemoDeviceID(owner.rawValue), current == epoch {
            ownDeviceID = deviceID
            // The list may have come first and still hold our own row.
            devices = visible(all)
            readOwnLabel()
        }
        // The label as set_device_label kept it: while OMEMO 2 is switched off
        // no row of the trust list carries one, ours included, and
        // device_label answers this device's own from libtacky's keeping.
        if ownDeviceID != 0,
           let label = try? await api.omemoDeviceLabel(owner.rawValue, jid: owner.rawValue, device: ownDeviceID),
           current == epoch {
            ownLabelRaw = label
        }
        if !isOwn, let enabled = try? await api.omemoIsEnabled(owner.rawValue, jid: peer.rawValue), current == epoch {
            isEnabled = enabled
        }
        if !isOwn, isChat {
            await readChatState(epoch: current)
        }
    }

    // MARK: - Writes

    /// Automatic trust, per account: optimistic here; libtacky keeps it and tells nothing back.
    func setAutoTrust(_ enabled: Bool) async {
        guard let api = self.api() else { return }
        autoTrust = enabled
        await api.omemoSetAutoTrust(owner.rawValue, enabled: enabled)
    }

    /// Blind trust, per account: optimistic here, `omemo BlindTrust` confirms it.
    func setBlindTrust(_ enabled: Bool) async {
        guard let api = self.api() else { return }
        if blindTrust != enabled {
            blindTrust = enabled
        }
        await api.omemoSetBlindTrust(owner.rawValue, enabled: enabled)
    }

    /// Rename this device: `omemo set_device_label`, optimistic here. libtacky
    /// keeps the label and publishes it on the OMEMO 2 device list, so while
    /// OMEMO 2 is switched off no `omemo TrustList` carries it back and
    /// `refresh` reads it with `omemo device_label`.
    func setOwnLabel(_ label: String) async {
        guard let api = self.api() else { return }
        let trimmed = label.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed != ownLabelRaw {
            ownLabelRaw = trimmed
        }
        await api.omemoSetDeviceLabel(owner.rawValue, label: trimmed)
    }

    /// One of the account's other devices, on its list: libtacky takes a wipe of this one as a reinstall, and has
    /// nothing to take off for one no list names.
    func canRemove(_ device: OMEMODevice) -> Bool {
        isOwn && device.active && ownDeviceID != 0 && device.id != ownDeviceID
    }

    /// The device taken off the account's lists and its bundles deleted (`omemo wipe_own_device`); false when any of it failed.
    func removeOwnDevice(_ device: Int) async -> Bool {
        guard isOwn, ownDeviceID != 0, device != ownDeviceID, let api = api() else { return false }
        isLoading = true
        let removed = await (try? api.omemoWipeOwnDevice(owner.rawValue, device: device)) ?? false
        await refresh()
        await env.ownVerify.readUndecided(owner)
        return removed
    }

    // MARK: - Private

    func api() -> TackyAPI? {
        do {
            return try env.api()
        } catch {
            errorMessage = XMPPError.from(error).message
            return nil
        }
    }

    private func startEventsIfNeeded() async {
        guard eventsTask == nil, let runtime = try? env.xmppRuntime() else { return }
        let owner = owner
        let peer = peer
        let events = await runtime.events { OMEMODevicesModel.wants($0, owner: owner, peer: peer) }
        eventsTask = Task { [weak self] in
            for await event in events {
                guard !Task.isCancelled, let self else { return }
                await self.handle(event)
            }
        }
    }

    /// The kinds `handle` acts on, picked on the runtime: the account's
    /// OMEMO news about this peer, its own identity and its connection.
    /// A catch-up's trust lists of every other contact never wake it.
    nonisolated static func wants(_ event: XMPPEvent, owner: BareJID, peer: BareJID) -> Bool {
        guard event.account == owner else { return false }
        let isPeer = { (jid: String) in jid.lowercased() == peer.rawValue }
        switch event.kind {
        case .omemoTrustList(let jid, _), .omemoEnabled(let jid, _), .omemoChatState(let jid), .omemoTrustChanged(let jid, _),
            .omemoFingerprintChanged(let jid, _, _):
            return isPeer(jid)

        case .presenceChanged(let jid):
            return isPeer(String(jid.prefix { $0 != "/" }))

        case .omemoBlindTrust, .omemoIdentityReady, .connectionState:
            return true

        default:
            return false
        }
    }

    private func handle(_ event: XMPPEvent) async {
        guard event.account == owner else { return }
        switch event.kind {
        case .omemoTrustList(let jid, let rows) where isPeer(jid):
            applyList(rows)
            if !isOwn, isChat {
                await readChatState(epoch: epoch)
            }

        case .omemoEnabled(let jid, let enabled) where isPeer(jid):
            if !isOwn {
                isEnabled = enabled
                if isChat { await readChatState(epoch: epoch) }
            }

        case .omemoChatState(let jid) where isPeer(jid):
            if !isOwn, isChat { await readChatState(epoch: epoch) }

        case .presenceChanged:
            await readClients()

        case .omemoBlindTrust(let enabled):
            blindTrust = enabled

        case .omemoIdentityReady(let device, let fingerprint):
            // A new account's identity, made after the connection was ready
            // and the refresh that followed read 0 and "".
            ownDeviceID = device
            ownFingerprint = fingerprint
            devices = visible(all)
            readOwnLabel()

        case .omemoTrustChanged(let jid, _) where isPeer(jid),
            .omemoFingerprintChanged(let jid, _, _) where isPeer(jid):
            await reloadList()
            if !isOwn, isChat {
                await readChatState(epoch: epoch)
            }

        case .connectionState(let state):
            connection = state
            if case .ready = state {
                await refresh()
            }

        default:
            break
        }
    }

    private func isPeer(_ jid: String) -> Bool {
        jid.lowercased() == peer.rawValue
    }

    /// The trust list alone, after a `TrustChanged` / `FingerprintChanged`
    /// that did not carry the rows.
    private func reloadList() async {
        guard let api = self.api() else { return }
        let current = epoch
        if let rows = try? await api.omemoTrustList(owner.rawValue, jid: peer.rawValue), current == epoch {
            applyList(rows)
        }
    }

    private func applyList(_ rows: [OmemoTrustRow]) {
        self.rows = rows
        nameRows()
        readOwnLabel()
        Task { await readClients() }
    }

    private func nameRows() {
        all = rows.map { OMEMODevice($0, client: clients[owner(of: $0)]?[$0.resource]) }.sortedForDisplay()
        devices = visible(all)
    }

    /// a room's list names each device's member
    private func owner(of row: OmemoTrustRow) -> String {
        row.jid.isEmpty ? peer.rawValue : row.jid
    }

    /// The clients of the people whose unnamed devices were seen on a resource; the rows are named again when
    /// one is new.
    private func readClients() async {
        guard !readingClients, let api = self.api() else { return }
        readingClients = true
        defer { readingClients = false }
        let people = Set(rows.filter { $0.label.isEmpty && !$0.resource.isEmpty }.map(owner))
        var known = clients
        for jid in people {
            known[jid, default: [:]].merge(await DeviceName.clients(api, account: owner.rawValue, jid: jid)) { $1 }
        }
        guard known != clients else { return }
        clients = known
        nameRows()
    }

    /// Our own row is dropped from the rows, but its label is ours to show:
    /// the verified one our OMEMO 2 list carries. An empty one says nothing
    /// (no row has a label while OMEMO 2 is switched off), so the label the
    /// user set, read from the setting, stays.
    private func readOwnLabel() {
        guard isOwn, ownDeviceID != 0 else { return }
        if let mine = all.first(where: { $0.id == ownDeviceID }), !mine.label.isEmpty {
            ownLabelRaw = mine.label
        }
    }

    private func visible(_ all: [OMEMODevice]) -> [OMEMODevice] {
        guard isOwn, ownDeviceID != 0 else { return all }
        return all.filter { $0.id != ownDeviceID }
    }
}
