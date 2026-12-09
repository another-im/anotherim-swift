import SwiftfulRouting
import SwiftUI

/// A group's OMEMO keys: whether it is encrypted and why not, "Only devices with modern encryption" while it
/// is, who stopped the last send, then every member's keys. All members' keys are heard while the page is
/// open (`RoomKeysListener`), not only those whose rows are on screen.
struct RoomKeysPage: View {
    @Environment(\.router) private var router
    @EnvironmentObject private var env: AppEnvironment
    @ObservedObject var room: RoomViewModel

    @State private var listener: RoomKeysListener?
    @State private var mode: TackyTypes.OmemoMode?
    /// the members in the order first shown, so trusting a key does not move a member under the finger
    @State private var order: [String] = []
    @Environment(\.sharedModal) private var modal

    var body: some View {
        List {
            statusSection
            unreachableSection
            membersSection
        }
        .listStyle(.insetGrouped)
        .listSectionSpacing(.compact)
        .tint(SharedStyle.Colors.Elements.active)
        .kitPageBar(String(localized: "Omemo.keys.title", defaultValue: "OMEMO keys"), subtitle: room.title)
        .task {
            await room.start()
            mode = try? await env.api().omemoMode(room.owner.rawValue, jid: room.roomJID)
        }
        .onDisappear {
            listener?.stop()
            room.stop()
        }
        .onChange(of: status?.members.map(\.jid) ?? [], initial: true) { _, jids in
            order += jids.filter { !order.contains($0) }
            let all = listener ?? RoomKeysListener(env: env, owner: room.owner)
            all.listen(to: jids)
            listener = all
        }
        .onChange(of: room.lastError) { _, error in
            guard let error else { return }
            router.showStatusToast(.warning(title: error))
            room.lastError = nil
        }
    }

    private var status: TackyTypes.OmemoRoomStatus? {
        room.state.omemo
    }

    private var statusSection: some View {
        Section {
            let isOn = status?.enabled ?? true
            KitRow(
                title: Self.title(status),
                subtitle: RoomPresentation.encryptionSummary(status),
                leading: {
                    KitIconTile(
                        systemImage: isOn ? "lock.fill" : "lock.open.fill",
                        tint: isOn ? SharedStyle.Colors.Status.green : SharedStyle.Colors.Status.orange
                    )
                },
                trailing: { EmptyView() }
            )
            if status?.enabled == true {
                KitToggleRow(
                    title: String(localized: "ContactInfo.modernOnly.title", defaultValue: "Only devices with modern encryption"),
                    subtitle: String(localized: "Rooms.modernOnly.subtitle", defaultValue: "Older apps won’t read your messages"),
                    isOn: Binding(get: { mode == .modern }, set: { isOn in Task { await setModernOnly(isOn) } })
                )
                .disabled(mode == nil || !room.isOnline)
            }
        }
    }

    /// who the last message could not be encrypted to, and whether it went to the rest
    @ViewBuilder private var unreachableSection: some View {
        if let status, !status.unreachable.isEmpty {
            KitSection(
                title: status.unreachableSent
                    ? String(localized: "Rooms.omemo.partlySent", defaultValue: "The last message did not reach everyone")
                    : String(localized: "Rooms.omemo.blocked", defaultValue: "The last message was not sent"),
                note: status.unreachableSent
                    ? String(localized: "Rooms.omemo.partlySent.note", defaultValue: "It went to the other members, but could not be encrypted to these")
                    : String(localized: "Rooms.omemo.blocked.note", defaultValue: "Not sent: it could not be encrypted to every member. Try again later, or turn encryption off")
            ) {
                ForEach(status.unreachable, id: \.jid) { member in
                    KitRow(room.displayName(ofJID: member.jid), subtitle: RoomPresentation.unreachableText(member.reason))
                }
            }
        }
    }

    @ViewBuilder private var membersSection: some View {
        if let status, status.eligible {
            KitSection(
                title: String(localized: "Rooms.omemo.membersDevices", defaultValue: "Members' devices"),
                note: String(localized: "Omemo.keys.hint", defaultValue: "Compare keys before marking one verified. Tap a key to copy")
            ) {
                if status.attention > 0 {
                    let count = status.attention
                    Text(String(localized: "Rooms.omemo.attention", defaultValue: "Need attention: \(count)"))
                        .font(SharedStyle.Fonts.subheadline)
                        .foregroundStyle(SharedStyle.Colors.Status.orange)
                }
                if status.members.isEmpty {
                    Text(String(localized: "Rooms.omemo.noMembers", defaultValue: "No other members are known yet"))
                        .font(SharedStyle.Fonts.subheadline)
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                }
            }
            ForEach(steady(status.members), id: \.jid) { member in
                if let model = listener?.model(for: member.jid) {
                    RoomMemberKeys(
                        model: model,
                        member: member,
                        name: room.displayName(ofJID: member.jid),
                        onVerify: { router.showModal(in: modal) { OMEMOVerifyKeysPage(model: model) } },
                        onError: { router.showStatusToast(.warning(title: $0)) }
                    )
                }
            }
        }
    }

    /// the members in the order first shown, newcomers at the end
    private func steady(_ members: [TackyTypes.OmemoMemberKeys]) -> [TackyTypes.OmemoMemberKeys] {
        let known = Set(order)
        let fresh = members.map(\.jid).filter { !known.contains($0) }
        let byJID = Dictionary(members.map { ($0.jid, $0) }, uniquingKeysWith: { first, _ in first })
        return (order + fresh).compactMap { byJID[$0] }
    }

    /// the state card's heading
    static func title(_ status: TackyTypes.OmemoRoomStatus?) -> String {
        guard let status else {
            return String(localized: "Omemo.state.checking", defaultValue: "Checking encryption…")
        }
        return status.enabled
            ? String(localized: "Omemo.state.on", defaultValue: "Encrypted with OMEMO")
            : String(localized: "ContactInfo.encryption.off", defaultValue: "Not encrypted")
    }

    private func setModernOnly(_ isOn: Bool) async {
        guard let api = try? env.api() else { return }
        let old = mode
        mode = isOn ? .modern : .auto
        do {
            try await api.omemoSetMode(room.owner.rawValue, jid: room.roomJID, mode: isOn ? .modern : .auto)
        } catch {
            mode = old
            let reason = XMPPError.from(error).message
            room.lastError = String(localized: "ContactInfo.modernOnly.failed", defaultValue: "Could not change the encryption: \(reason)")
        }
    }
}

/// One member's keys: the name over them with the QR check, how many are trusted and why they need attention,
/// then the keys themselves (`OMEMOKeyRows`).
struct RoomMemberKeys: View {
    @ObservedObject var model: OMEMODevicesModel
    let member: TackyTypes.OmemoMemberKeys
    let name: String
    let onVerify: () -> Void
    let onError: (String) -> Void

    var body: some View {
        Section {
            summary
            OMEMOKeyRows(model: model, onError: onError)
        } header: {
            OMEMOKeysHeader(title: name == member.jid ? name : "\(name) · \(member.jid)", onVerify: onVerify)
        }
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: SharedStyle.Space.x2) {
            let keys = member.keys
            let trusted = member.trusted
            Text(String(localized: "Rooms.omemo.keyCounts", defaultValue: "Keys: \(keys), trusted: \(trusted)"))
                .font(SharedStyle.Fonts.footnote)
                .foregroundStyle(SharedStyle.Colors.Text.sub)
            if member.attention {
                Text(Self.attention(member))
                    .font(SharedStyle.Fonts.footnote)
                    .foregroundStyle(SharedStyle.Colors.Status.orange)
            }
        }
    }

    /// why a member needs attention
    static func attention(_ member: TackyTypes.OmemoMemberKeys) -> String {
        if !member.reason.isEmpty { return RoomPresentation.unreachableText(member.reason) }
        if member.compromised > 0 {
            let count = member.compromised
            return String(localized: "Rooms.omemo.compromised", defaultValue: "Compromised keys: \(count)")
        }
        if member.keys == 0 || member.keys == member.untrusted {
            return String(localized: "Rooms.omemo.noUsableKeys", defaultValue: "no usable OMEMO keys")
        }
        if member.undecided > 0 {
            return String(localized: "Rooms.omemo.undecidedHeld", defaultValue: "Undecided keys are not encrypted to: trust or distrust them")
        }
        return RoomPresentation.unreachableText("no_usable_device")
    }
}
