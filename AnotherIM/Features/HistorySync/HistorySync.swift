import SwiftUI

/// A verified device of the account asking to fetch this one's encrypted history (`history <Asked>`).
struct HistoryAsk: Identifiable, Equatable, Sendable {
    let account: BareJID
    let device: Int
    /// The name that device gave itself, '' for none.
    let label: String
    let fingerprint: String

    var id: String { "\(account.rawValue) \(device)" }
    var name: String { HistorySync.deviceName(label, device: device) }
}

/// The account page's one line about it.
enum HistoryLine: Equatable {
    /// No other device is verified, so nothing is asked of anyone.
    case verify
    /// A device was asked and its user has not said yes.
    case waiting(name: String)
    /// A device's whole history is pulled, `done` of `total` chats (0 of 0 before they are listed).
    case fetching(done: Int, total: Int)
    case current
}

/// The encrypted history the account's devices fetch from each other (anotherim-js
/// state/history-sync.ts; libtacky `history`, https://ns.another.im/history/0). libtacky
/// does the asking by itself; the app's part is the switch on the account page
/// (`history_sync`), one line on where it stands, the verified devices each allowed or not,
/// the question on the device that is asked (`<Asked>`, one at a time, Allow after the
/// device's own unlock), and a chat showing what this device cannot read asked for first.
@MainActor
final class HistorySync: ObservableObject {
    /// The setting libtacky reads: "0" off; unset or "1" on.
    static let key = "history_sync"
    /// The setting of the 1.3.0 release candidates, read while `history_sync` is unset; never written.
    static let oldKey = "history_relay"
    /// A chat is asked for again at the earliest after this long.
    static let chatPause: TimeInterval = 60

    @Published private(set) var on: [BareJID: Bool] = [:]
    @Published private(set) var status: [BareJID: TackyTypes.HistoryStatus] = [:]
    @Published private(set) var devices: [BareJID: [TackyTypes.HistoryDevice]] = [:]
    @Published private(set) var progress: [BareJID: (done: Int, total: Int)] = [:]
    /// The questions, the first on screen.
    @Published private(set) var queue: [HistoryAsk] = []
    /// Why Allow did nothing (the unlock could not ask), '' otherwise.
    @Published var notice = ""

    private let api: @MainActor () -> TackyAPI?
    /// The device's own unlock (Face ID, Touch ID, passcode); true when the person is confirmed.
    private let confirm: @MainActor (String) async -> Bool
    private var looked: Set<BareJID> = []
    private var chatAsked: [String: Date] = [:]

    init(api: @escaping @MainActor () -> TackyAPI?, confirm: @escaping @MainActor (String) async -> Bool) {
        self.api = api
        self.confirm = confirm
    }

    nonisolated static func deviceName(_ label: String, device: Int) -> String {
        label.isEmpty ? String(localized: "History.device", defaultValue: "Device \(device)") : label
    }

    nonisolated static func shortFingerprint(_ fingerprint: String) -> String {
        String(fingerprint.filter { !$0.isWhitespace }.prefix(8))
    }

    var pending: HistoryAsk? { queue.first }

    // MARK: Events

    func handle(_ event: XMPPEvent) {
        guard let account = event.account else { return }
        switch event.kind {
        case .historyAsked(let asked):
            guard let device = asked.device, device != 0,
                  !queue.contains(where: { $0.account == account && $0.device == device })
            else { return }
            queue.append(HistoryAsk(account: account, device: device, label: asked.label ?? "", fingerprint: asked.fingerprint ?? ""))
            again(account)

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
        case .historyAsked, .historyChanged, .omemoTrustChanged, .accountRemoved: true
        default: false
        }
    }

    private func forget(_ account: BareJID) {
        on[account] = nil
        status[account] = nil
        devices[account] = nil
        progress[account] = nil
        looked.remove(account)
        queue.removeAll { $0.account == account }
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
        Task { await refresh(account) }
    }

    func set(_ account: BareJID, on value: Bool) async {
        guard let api = api() else { return }
        on[account] = value
        await api.settingSet(Self.key, value: value ? "1" : "0", acc: account.rawValue)
        // turned on: what this device lacks is asked for now, not at the next catch-up
        if value { await api.historyAsk(account.rawValue) }
        await refresh(account)
    }

    /// The account page's one line for it: off, on, or on with how many of the verified devices may
    /// fetch; nil until read.
    func summary(_ account: BareJID) -> String? {
        guard let isOn = on[account] else { return nil }
        guard isOn else { return String(localized: "History.summary.off", defaultValue: "Off") }
        let list = devices[account] ?? []
        guard !list.isEmpty else { return String(localized: "History.summary.on", defaultValue: "On") }
        let allowed = list.filter { $0.allowed == "yes" }.count
        return String(localized: "History.summary.devices", defaultValue: "On · \(allowed) of \(list.count)")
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

    /// A device's row: yes after the person's unlock, as the question's Allow; no at once.
    func setAllowed(_ account: BareJID, device: Int, _ yes: Bool) async {
        guard let api = api() else { return }
        if yes {
            let label = devices[account]?.first { $0.device == device }?.label ?? ""
            guard await confirm(Self.deviceName(label, device: device)) else {
                await refresh(account)
                return
            }
            try? await api.historyAllow(account.rawValue, device: device)
        } else {
            try? await api.historyDeny(account.rawValue, device: device)
        }
        queue.removeAll { $0.account == account && $0.device == device }
        await refresh(account)
    }

    // MARK: The question

    /// Allow: the device's own unlock, then `history allow`; backed out of or failed, the question stays.
    func allow() async {
        guard let ask = pending, let api = api() else { return }
        notice = ""
        guard await confirm(ask.name) else {
            notice = String(localized: "History.ask.notConfirmed", defaultValue: "It was not confirmed that it is you")
            return
        }
        do {
            try await api.historyAllow(ask.account.rawValue, device: ask.device)
        } catch {
            notice = ErrorText.message(error)
            return
        }
        next(ask)
    }

    /// Don't allow; a refusal that did not go through keeps the question with why.
    func deny() async {
        guard let ask = pending, let api = api() else { return }
        notice = ""
        do {
            try await api.historyDeny(ask.account.rawValue, device: ask.device)
        } catch {
            notice = ErrorText.message(error)
            return
        }
        next(ask)
    }

    /// Closed: nothing decided; the device's row on the account page still can.
    func later() {
        guard let ask = pending else { return }
        next(ask)
    }

    private func next(_ ask: HistoryAsk) {
        queue.removeAll { $0.id == ask.id }
        notice = ""
        again(ask.account)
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

/// The question on the device that is asked, one at a time, from the root screen: Allow runs the
/// device's own unlock first; Don't Allow is `deny`; Later decides nothing.
struct HistoryAskAlert: ViewModifier {
    @ObservedObject var sync: HistorySync
    /// Only over the tabs, and after the other questions (a certificate, a key).
    let isActive: Bool

    func body(content: Content) -> some View {
        let ask = isActive ? sync.pending : nil
        content.alert(
            String(localized: "History.ask.title", defaultValue: "Allow this device to fetch encrypted history?"),
            isPresented: Binding(get: { ask != nil }, set: { _ in }),
            presenting: ask
        ) { _ in
            Button(String(localized: "History.ask.allow", defaultValue: "Allow")) {
                Task { await sync.allow() }
            }
            Button(String(localized: "History.ask.deny", defaultValue: "Don’t Allow"), role: .destructive) {
                Task { await sync.deny() }
            }
            Button(String(localized: "History.ask.later", defaultValue: "Later"), role: .cancel) {
                sync.later()
            }
        } message: { ask in
            let key = HistorySync.shortFingerprint(ask.fingerprint)
            let notice = sync.notice.isEmpty ? "" : "\n\n\(sync.notice)"
            Text(String(
                localized: "History.ask.message",
                defaultValue: "\(ask.name) (\(key)), a device of \(ask.account.rawValue) you verified, asks for the messages kept here. You will be asked to confirm it is you."
            ) + notice)
        }
    }
}

/// The account page's rows (anotherim-js account-fields.ts `historyRows`): the switch, one line on
/// where it stands, then each verified device with whether it may fetch from this one (turning one
/// on asks for the person's unlock first). Nothing until the switch is read.
struct HistorySyncSection: View {
    @ObservedObject var sync: HistorySync
    let account: BareJID
    let onVerify: () -> Void

    var body: some View {
        if let on = sync.on[account] {
            SharedSection {
                InfoToggleRow(
                    title: String(localized: "History.switch", defaultValue: "Share history between my devices"),
                    subtitle: String(localized: "History.switch.subtitle", defaultValue: "Only with devices you verified"),
                    isOn: Binding(get: { on }, set: { value in Task { await sync.set(account, on: value) } })
                )
                if on, let line = sync.line(account) {
                    lineRow(line)
                }
                if on {
                    ForEach(sync.devices[account] ?? [], id: \.device) { device in
                        InfoToggleRow(
                            title: String(
                                localized: "History.device.allow",
                                defaultValue: "Let \(HistorySync.deviceName(device.label, device: device.device)) fetch history"
                            ),
                            subtitle: HistorySync.shortFingerprint(device.fingerprint),
                            isOn: Binding(
                                get: { device.allowed == "yes" },
                                set: { yes in Task { await sync.setAllowed(account, device: device.device, yes) } }
                            )
                        )
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func lineRow(_ line: HistoryLine) -> some View {
        switch line {
        case .verify:
            Button(String(localized: "History.line.verify", defaultValue: "Verify another device to get older messages"), action: onVerify)
                .font(SharedStyle.Fonts.callout)

        case .waiting(let name):
            note(String(localized: "History.line.waiting", defaultValue: "Waiting for approval on \(name)"))

        case .fetching(let done, let total):
            note(total > 0
                ? String(localized: "History.line.fetchingCount", defaultValue: "Fetching encrypted history… \(done) of \(total) chats")
                : String(localized: "History.line.fetching", defaultValue: "Fetching encrypted history…"))

        case .current:
            note(String(localized: "History.line.current", defaultValue: "Up to date"))
        }
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(SharedStyle.Fonts.subheadline)
            .foregroundStyle(SharedStyle.Colors.Text.sub)
    }
}

/// The account page's one line for the history its devices share: off, on, or on with how many of the
/// verified devices may fetch; a tap opens the page with the switch and each device
struct HistorySyncRow: View {
    @ObservedObject var sync: HistorySync
    let account: BareJID
    let action: () -> Void

    var body: some View {
        if let on = sync.on[account] {
            SharedListAttributedRow(
                leadingItem: { SharedSettingsItemSystemIcon(iconName: "clock.arrow.2.circlepath") },
                title: String(localized: "History.section", defaultValue: "Encrypted history"),
                trailingItem: {
                    HStack(spacing: SharedStyle.Space.x4) {
                        Text(summary(on))
                            .font(SharedStyle.Fonts.subheadline)
                            .foregroundStyle(SharedStyle.Colors.Text.sub)
                        SharedSettingsAccessoryItem(type: .app)
                    }
                },
                action: action
            )
        }
    }

    private func summary(_ on: Bool) -> String {
        guard on else { return String(localized: "History.summary.off", defaultValue: "Off") }
        let devices = sync.devices[account] ?? []
        guard !devices.isEmpty else { return String(localized: "History.summary.on", defaultValue: "On") }
        let allowed = devices.filter { $0.allowed == "yes" }.count
        return String(localized: "History.summary.devices", defaultValue: "On · \(allowed) of \(devices.count)")
    }
}

/// The history's own page: the switch, where it stands, and each verified device
struct HistorySyncScreen: View {
    @ObservedObject var sync: HistorySync
    let account: BareJID
    let onVerify: () -> Void

    var body: some View {
        Form {
            HistorySyncSection(sync: sync, account: account, onVerify: onVerify)
        }
        .background(SharedStyle.Colors.Background.light)
        .sharedTopBar(
            title: String(localized: "History.section", defaultValue: "Encrypted history"),
            subtitle: nil,
            leading: {
                PageBackButton()
            }
        )
    }
}
