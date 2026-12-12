import SwiftfulRouting
import SwiftUI

/// The account page's one line for the history its devices share: off, on, or on with how many of the verified
/// devices may fetch. Nothing until the switch is read.
struct HistorySyncRow: View {
    @ObservedObject var sync: HistorySync
    let account: BareJID
    let action: () -> Void

    var body: some View {
        if let summary {
            KitNavigationRow(action: action) {
                KitRow(
                    title: String(localized: "History.section", defaultValue: "Encrypted history"),
                    showsChevron: true,
                    leading: { KitIconTile(systemImage: "clock.arrow.2.circlepath", tint: Color(.systemTeal)) },
                    trailing: {
                        Text(summary)
                            .font(SharedStyle.Fonts.body)
                            .foregroundStyle(SharedStyle.Colors.Text.sub)
                            .fixedSize()
                    }
                )
            }
        }
    }

    /// off, on, or on with how many of the verified devices may fetch; nil until the switch is read
    private var summary: String? {
        guard let isOn = sync.on[account] else { return nil }
        guard isOn else { return String(localized: "History.summary.off", defaultValue: "Off") }
        let devices = sync.devices[account] ?? []
        guard !devices.isEmpty else { return String(localized: "History.summary.on", defaultValue: "On") }
        let allowed = devices.filter { $0.allowed == "yes" }.count
        return String(localized: "History.summary.devices", defaultValue: "On · \(allowed) of \(devices.count)")
    }
}

/// The history an account's devices fetch from each other: the switch, one line on where it stands, and each
/// verified device with whether it may fetch from this one (turning one on asks for the person's unlock first).
struct HistorySyncPage: View {
    @Environment(\.router) private var router
    @ObservedObject var sync: HistorySync
    let account: BareJID
    let onVerify: () -> Void

    var body: some View {
        KitList {
            if let isOn = sync.on[account] {
                Section {
                    KitToggleRow(
                        title: String(localized: "History.switch", defaultValue: "Share history between my devices"),
                        subtitle: String(localized: "History.switch.subtitle", defaultValue: "Only with devices you verified"),
                        isOn: Binding(get: { isOn }, set: { value in Task { await sync.set(account, on: value) } })
                    )
                    if isOn, let line = sync.line(account) {
                        lineRow(line)
                    }
                }
                if isOn, let devices = sync.devices[account], !devices.isEmpty {
                    KitSection(
                        title: String(localized: "History.devices", defaultValue: "Verified devices"),
                        note: String(localized: "History.devices.note", defaultValue: "A device you allow fetches the messages kept here. You confirm it is you first")
                    ) {
                        ForEach(devices, id: \.device) { deviceRow($0) }
                    }
                }
            } else {
                Section {
                    ProgressView()
                        .frame(maxWidth: .infinity)
                }
            }
        }
        .listStyle(.insetGrouped)
        .kitBar(
            String(localized: "History.section", defaultValue: "Encrypted history"),
            subtitle: account.rawValue,
            leading: { KitBackButton { router.dismissScreen() } }
        )
        .task { await sync.load(account) }
    }

    private func deviceRow(_ device: TackyTypes.HistoryDevice) -> some View {
        let name = HistorySync.deviceName(device.label, device: device.device)
        return KitToggleRow(
            title: String(localized: "History.device.allow", defaultValue: "Let \(name) fetch history"),
            subtitle: HistorySync.shortFingerprint(device.fingerprint),
            isOn: Binding(
                get: { device.allowed == "yes" },
                set: { yes in Task { await sync.setAllowed(account, device: device.device, yes) } }
            )
        )
    }

    @ViewBuilder
    private func lineRow(_ line: HistoryLine) -> some View {
        switch line {
        case .verify:
            Button(String(localized: "History.line.verify", defaultValue: "Verify another device to get older messages"), action: onVerify)
                .font(SharedStyle.Fonts.callout)
                .foregroundStyle(SharedStyle.Colors.Elements.active)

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

/// The question on the device that is asked, one at a time: Allow runs the device's own unlock first, Don't
/// Allow refuses, Later decides nothing and the next in the queue comes up.
struct HistoryAskAlert: ViewModifier {
    @ObservedObject var sync: HistorySync
    /// only over the tabs, and after the other questions (a certificate, a key)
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
            Text(Self.message(ask, notice: sync.notice))
        }
    }

    static func message(_ ask: HistoryAsk, notice: String) -> String {
        let name = ask.name
        let key = HistorySync.shortFingerprint(ask.fingerprint)
        let address = ask.account.rawValue
        let words = String(
            localized: "History.ask.message",
            defaultValue: "\(name) (\(key)), a device of \(address) you verified, asks for the messages kept here. You will be asked to confirm it is you."
        )
        return notice.isEmpty ? words : words + "\n\n" + notice
    }
}
