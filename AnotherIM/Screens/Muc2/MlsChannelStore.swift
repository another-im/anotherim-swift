import Foundation

/// MLS channels for the app (libtacky's `mls channel_*`, MLS-API.md;
/// anotherim-js `state/mls-channels.ts`): each channel's status and its
/// group's devices, read when first asked and kept current by
/// `<ChannelStatus>`; join, leave, remove a device, turn MLS on, the
/// owner's history setting. One per app (`AppEnvironment.mlsChannels`): the
/// chat's lock, its composer and the channel's sheet read the same one.
///
/// Written blind on 2026-11-23 (TACKY-MIGRATION.md §11).
@MainActor
final class MlsChannelStore: ObservableObject {
    private struct Account {
        var status: [String: TackyTypes.MlsChannelStatus] = [:]
        var devices: [String: [TackyTypes.MlsChannelDevice]] = [:]
        var asking: Set<String> = []
    }

    /// Bumped on every change, for the views that read through the methods.
    @Published private(set) var revision: UInt64 = 0

    private let runtime: XMPPRuntime?
    private var accounts: [BareJID: Account] = [:]
    private var eventsTask: Task<Void, Never>?
    /// The app's own retries of a join refused for its epoch, on top of libtacky's.
    private static let joinRetries = 3

    init(runtime: XMPPRuntime?) {
        self.runtime = runtime
    }

    deinit {
        eventsTask?.cancel()
    }

    private var api: TackyAPI? { runtime?.api }

    private func changed() {
        revision &+= 1
    }

    // MARK: - Reading

    /// The channel's status; nil until read (asked once, the events keep it).
    func status(_ owner: BareJID, _ channel: String) -> TackyTypes.MlsChannelStatus? {
        startEventsIfNeeded()
        let key = RoomAddress.room(channel)
        let found = accounts[owner]?.status[key]
        if found == nil, accounts[owner]?.asking.contains("s \(key)") != true {
            Task { await refreshStatus(owner, key) }
        }
        return found
    }

    func refreshStatus(_ owner: BareJID, _ channel: String) async {
        guard let api else { return }
        let key = RoomAddress.room(channel)
        accounts[owner, default: Account()].asking.insert("s \(key)")
        if let found = try? await api.mlsChannelStatus(owner.rawValue, channel: key) {
            accounts[owner, default: Account()].status[key] = found
        }
        accounts[owner, default: Account()].asking.remove("s \(key)")
        changed()
    }

    /// The group's devices; nil until read, read again on every status change.
    func devices(_ owner: BareJID, _ channel: String) -> [TackyTypes.MlsChannelDevice]? {
        startEventsIfNeeded()
        let key = RoomAddress.room(channel)
        let found = accounts[owner]?.devices[key]
        if found == nil, accounts[owner]?.asking.contains("d \(key)") != true {
            Task { await refreshDevices(owner, key) }
        }
        return found
    }

    func refreshDevices(_ owner: BareJID, _ channel: String) async {
        guard let api else { return }
        let key = RoomAddress.room(channel)
        accounts[owner, default: Account()].asking.insert("d \(key)")
        if let found = try? await api.mlsChannelMembers(owner.rawValue, channel: key) {
            accounts[owner, default: Account()].devices[key] = found
        }
        accounts[owner, default: Account()].asking.remove("d \(key)")
        changed()
    }

    /// What the composer and the lock show.
    func gate(_ owner: BareJID, _ channel: String) -> MlsChannelRules.Gate {
        MlsChannelRules.gate(status(owner, channel))
    }

    // MARK: - Verbs

    /// Join the channel's group. libtacky retries a `conflict` itself; a
    /// refusal of the verb (no MLS, no OMEMO identity yet) comes back as words.
    @discardableResult
    func join(_ owner: BareJID, channel: String) async -> String? {
        guard let api else { return XMPPError.notRunning.message }
        let key = RoomAddress.room(channel)
        var last: String?
        for _ in 0..<Self.joinRetries {
            do {
                try await api.mlsChannelJoin(owner.rawValue, channel: key)
                return nil
            } catch {
                last = XMPPError.from(error).message
            }
        }
        return last
    }

    func leave(_ owner: BareJID, channel: String) async -> String? {
        guard let api else { return XMPPError.notRunning.message }
        do {
            try await api.mlsChannelLeave(owner.rawValue, channel: RoomAddress.room(channel))
            return nil
        } catch {
            return XMPPError.from(error).message
        }
    }

    /// Ask the service to remove a device: an unvouched one, or one of ours.
    func remove(_ owner: BareJID, channel: String, device: TackyTypes.MlsChannelDevice) async -> String? {
        guard let api else { return XMPPError.notRunning.message }
        let key = RoomAddress.room(channel)
        do {
            try await api.mlsChannelRemove(
                owner.rawValue, channel: key, leaf: device.leaf, reason: device.vouched ? nil : "unvouched"
            )
        } catch {
            return XMPPError.from(error).message
        }
        await refreshDevices(owner, key)
        return nil
    }

    /// An owner turns MLS on for a channel (its plain-MUC occupants leave).
    func enable(_ owner: BareJID, channel: String) async -> String? {
        guard let api else { return XMPPError.notRunning.message }
        do {
            try await api.mlsChannelEnable(owner.rawValue, channel: RoomAddress.room(channel), on: true)
            return nil
        } catch {
            return XMPPError.from(error).message
        }
    }

    func setHistoryFromMembers(_ owner: BareJID, channel: String, on: Bool) async -> String? {
        guard let api else { return XMPPError.notRunning.message }
        do {
            try await api.mlsChannelSet(owner.rawValue, channel: RoomAddress.room(channel), historyFromMembers: on)
            return nil
        } catch {
            return XMPPError.from(error).message
        }
    }
}

// MARK: - Events

extension MlsChannelStore {
    nonisolated static func wants(_ event: XMPPEvent) -> Bool {
        switch event.kind {
        case .mlsChannel, .connectionState(.ready), .accountRemoved:
            return true

        default:
            return false
        }
    }

    private func startEventsIfNeeded() {
        guard eventsTask == nil, let runtime else { return }
        eventsTask = Task { @MainActor [weak self] in
            let events = await runtime.events(where: MlsChannelStore.wants)
            for await event in events {
                guard !Task.isCancelled, let self else { return }
                self.handle(event)
            }
        }
    }

    func handle(_ event: XMPPEvent) {
        guard let owner = event.account else { return }
        switch event.kind {
        case .mlsChannel(let change):
            apply(change, owner: owner)

        case .connectionState(.ready):
            // A reconnect: what is shown is read again.
            for key in accounts[owner]?.status.keys.map({ $0 }) ?? [] {
                Task { await refreshStatus(owner, key) }
            }

        case .accountRemoved:
            accounts[owner] = nil
            changed()

        default:
            break
        }
    }

    func apply(_ change: MlsChannelEvent, owner: BareJID) {
        accounts[owner, default: Account()].status[change.channel] = change.status
        // The devices move with every commit: read again when they were shown.
        if accounts[owner]?.devices[change.channel] != nil {
            Task { await refreshDevices(owner, change.channel) }
        }
        changed()
    }
}
