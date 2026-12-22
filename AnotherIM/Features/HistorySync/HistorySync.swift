import Foundation

/// The account page's one line about it.
enum HistoryLine: Equatable {
    /// No other device is verified, so nothing is asked of anyone.
    case verify
    /// A device older than libtacky 1.4 was asked and its user has not said yes.
    case waiting(name: String)
    /// A device's whole history is pulled, `done` of `total` chats (0 of 0 before they are listed).
    case fetching(done: Int, total: Int)
    case current
}

/// The encrypted history the account's devices fetch from each other (anotherim-js
/// state/history-sync.ts; libtacky `history`, https://ns.another.im/history/0). libtacky
/// does the asking and the answering by itself, between devices verified on both sides; the
/// app's part is the switch on the account page (`history_sync`), one line on where it
/// stands, and a chat showing what this device cannot read asked for first.
@MainActor
final class HistorySync: ObservableObject {
    /// The setting libtacky reads: "0" off; unset or "1" on.
    static let key = "history_sync"
    /// The older setting libtacky reads while `history_sync` is unset; never written.
    static let oldKey = "history_relay"
    /// A chat is asked for again at the earliest after this long.
    static let chatPause: TimeInterval = 60

    @Published private(set) var on: [BareJID: Bool] = [:]
    @Published private(set) var status: [BareJID: TackyTypes.HistoryStatus] = [:]
    @Published private(set) var devices: [BareJID: [TackyTypes.HistoryDevice]] = [:]
    @Published private(set) var progress: [BareJID: (done: Int, total: Int)] = [:]

    private let api: @MainActor () -> TackyAPI?
    private var looked: Set<BareJID> = []
    private var chatAsked: [String: Date] = [:]
    /// the accounts being read again, true when an event came meanwhile and they are read once more
    private var refreshing: [BareJID: Bool] = [:]

    init(api: @escaping @MainActor () -> TackyAPI?) {
        self.api = api
    }

    nonisolated static func deviceName(_ label: String, device: Int) -> String {
        label.isEmpty ? String(localized: "History.device", defaultValue: "Device \(device)") : label
    }

    // MARK: Events

    func handle(_ event: XMPPEvent) {
        guard let account = event.account else { return }
        switch event.kind {
        case .historyChanged(let name, let done, let total):
            if name == "Progress" { progress[account] = (done, total) }
            if name == "Pulled" { progress[account] = nil }
            again(account)

        case .omemoTrustChanged(let jid, _) where (try? BareJID(jid)) == account:
            again(account)

        case .accountRemoved:
            forget(account)

        default:
            break
        }
    }

    nonisolated static func wants(_ event: XMPPEvent) -> Bool {
        switch event.kind {
        case .historyChanged, .omemoTrustChanged, .accountRemoved: true
        default: false
        }
    }

    private func forget(_ account: BareJID) {
        on[account] = nil
        status[account] = nil
        devices[account] = nil
        progress[account] = nil
        looked.remove(account)
    }

    // MARK: The switch and where it stands

    /// Read the switch, the status and the devices; the page calls it as it opens.
    func load(_ account: BareJID) async {
        guard let api = api() else { return }
        looked.insert(account)
        var value = (try? await api.settingGet(Self.key, acc: account.rawValue)) ?? ""
        if value.isEmpty { value = (try? await api.settingGet(Self.oldKey, acc: account.rawValue)) ?? "" }
        on[account] = value != "0"
        await refresh(account)
    }

    func refresh(_ account: BareJID) async {
        guard let api = api() else { return }
        if let read = try? await api.historyStatus(account.rawValue) {
            status[account] = read
            if !read.pulling { progress[account] = nil }
        }
        if let list = try? await api.historyDevices(account.rawValue) {
            devices[account] = list
        }
    }

    private func again(_ account: BareJID) {
        guard looked.contains(account) else { return }
        guard refreshing[account] == nil else {
            refreshing[account] = true
            return
        }
        refreshing[account] = false
        Task { [weak self] in
            var more = true
            while more, let sync = self {
                await sync.refresh(account)
                more = sync.refreshing[account] == true
                sync.refreshing[account] = more ? false : nil
            }
        }
    }

    func set(_ account: BareJID, on value: Bool) async {
        guard let api = api() else { return }
        on[account] = value
        await api.settingSet(Self.key, value: value ? "1" : "0", acc: account.rawValue)
        // turned on: what this device lacks is asked for now, not at the next catch-up
        if value { await api.historyAsk(account.rawValue) }
        await refresh(account)
    }

    func line(_ account: BareJID) -> HistoryLine? {
        guard on[account] != false, let status = status[account], status.mode != "off" else { return nil }
        guard status.verified > 0 else { return status.online > 0 || status.unreadable > 0 ? .verify : nil }
        if let device = status.waiting.first {
            let label = devices[account]?.first { $0.device == device }?.label ?? ""
            return .waiting(name: Self.deviceName(label, device: device))
        }
        if let progress = progress[account] { return .fetching(done: progress.done, total: progress.total) }
        if status.pulling { return .fetching(done: 0, total: 0) }
        return .current
    }

    // MARK: A chat

    /// A chat shows messages this device cannot read: the other devices are asked for it first,
    /// once a minute at most.
    func askChat(_ account: BareJID, chat: String, now: Date = Date()) {
        guard on[account] != false, let api = api() else { return }
        let key = "\(account.rawValue)\n\(chat)"
        if let last = chatAsked[key], now.timeIntervalSince(last) < Self.chatPause { return }
        chatAsked[key] = now
        Task { await api.historyAsk(account.rawValue, jid: chat) }
    }
}
