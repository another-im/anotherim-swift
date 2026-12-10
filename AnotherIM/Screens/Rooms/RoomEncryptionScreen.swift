import SwiftfulRouting
import SwiftUI

/// A group's OMEMO keys (anotherim-js encryption-info.ts `#renderRoom`, the
/// "OMEMO keys" window on a room): the state card -- encrypted, switched
/// off, or why the room cannot be (it needs to be members-only and
/// non-anonymous) -- with "Only devices with modern encryption" while it
/// is encrypted; who stopped the last send that failed; then every
/// member's keys, each member's own list with the QR check, as a 1:1
/// chat's. The switch is the padlock's long press, as for a contact.
struct RoomEncryptionScreen: View {
    @Environment(\.router) private var router
    @Environment(\.sharedModal) private var modal
    @EnvironmentObject private var env: AppEnvironment
    @ObservedObject var room: RoomViewModel

    @State private var mode: TackyTypes.OmemoMode?
    /// The members in the order the window first showed them, so trusting a
    /// member's keys does not move their card under the finger (encryption-info.ts `#steadyOrder`).
    @State private var order: [String] = []
    /// every member's keys heard while the window is open, not only while their card is on screen
    @State private var listened: [String: OMEMODevicesModel] = [:]

    var body: some View {
        List {
            statusSection
            unreachableSection
            membersSection
        }
        .listSectionSpacing(.compact)
        .background(SharedStyle.Colors.Background.light)
        .sharedPageBar(title: String(localized: "Omemo.keys.title", defaultValue: "OMEMO keys"), subtitle: room.title)
        .task {
            listen(to: order)
            await room.start()
            mode = try? await env.api().omemoMode(room.owner.rawValue, jid: room.roomJID)
        }
        .onDisappear {
            room.stop()
            stopListening()
        }
        .onChange(of: status?.members.map(\.jid) ?? [], initial: true) { _, jids in
            order += jids.filter { !order.contains($0) }
            listen(to: order)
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
        SharedSection {
            HStack(alignment: .top, spacing: SharedStyle.Space.x12) {
                let on = status?.enabled ?? true
                Image(systemName: on ? "lock.fill" : "lock.open.fill")
                    .font(SharedStyle.Fonts.glyph)
                    .foregroundStyle(on ? SharedStyle.Colors.Status.green : SharedStyle.Colors.Status.orange)
                    .frame(width: 24)
                VStack(alignment: .leading, spacing: SharedStyle.Space.x2) {
                    Text(Self.title(status))
                        .font(SharedStyle.Fonts.callout.weight(.semibold))
                        .foregroundStyle(SharedStyle.Colors.Text.main)
                    Text(RoomPresentation.encryptionSummary(status))
                        .font(SharedStyle.Fonts.subheadline)
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                }
            }
            .padding(.vertical, SharedStyle.Space.x8)
            .accessibilityElement(children: .combine)

            if status?.enabled == true {
                Toggle(isOn: Binding(get: { mode == .modern }, set: { on in Task { await setModernOnly(on) } })) {
                    Text(String(localized: "ContactInfo.modernOnly.title", defaultValue: "Only devices with modern encryption"))
                    Text(String(localized: "Rooms.modernOnly.subtitle", defaultValue: "Older apps won’t read your messages"))
                }
                .tint(SharedStyle.Colors.Elements.active)
                .disabled(mode == nil || !room.isOnline)
            }
        }
    }

    /// Who the last message could not be encrypted to, and whether it went to the rest.
    @ViewBuilder private var unreachableSection: some View {
        if let status, !status.unreachable.isEmpty {
            SharedSection {
                ForEach(status.unreachable, id: \.jid) { member in
                    VStack(alignment: .leading, spacing: SharedStyle.Space.x2) {
                        Text(room.displayName(ofJID: member.jid))
                            .font(SharedStyle.Fonts.callout.weight(.semibold))
                        Text(RoomPresentation.unreachableText(member.reason))
                            .font(SharedStyle.Fonts.caption)
                            .foregroundStyle(SharedStyle.Colors.Text.sub)
                    }
                }
            } header: {
                Text(status.unreachableSent
                    ? String(localized: "Rooms.omemo.partlySent", defaultValue: "The last message did not reach everyone")
                    : String(localized: "Rooms.omemo.blocked", defaultValue: "The last message was not sent"))
            } footer: {
                Text(status.unreachableSent
                    ? String(localized: "Rooms.omemo.partlySent.note", defaultValue: "It went to the other members, but could not be encrypted to these")
                    : String(localized: "Rooms.omemo.blocked.note", defaultValue: "Not sent: it could not be encrypted to every member. Try again later, or turn encryption off"))
            }
        }
    }

    /// "Members' devices": the hint, then a section per member.
    @ViewBuilder private var membersSection: some View {
        if let status, status.eligible {
            SharedSection {
                if status.attention > 0 {
                    Text(String(localized: "Rooms.omemo.attention", defaultValue: "Need attention: \(status.attention)"))
                        .font(SharedStyle.Fonts.subheadline)
                        .foregroundStyle(SharedStyle.Colors.Status.orange)
                }
                if status.members.isEmpty {
                    Text(String(localized: "Rooms.omemo.noMembers", defaultValue: "No other members are known yet"))
                        .font(SharedStyle.Fonts.subheadline)
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                }
            } header: {
                Text(String(localized: "Rooms.omemo.membersDevices", defaultValue: "Members' devices"))
            } footer: {
                Text(String(
                    localized: "Omemo.keys.hint",
                    defaultValue: "Compare keys before marking one verified. Tap a key to copy"
                ))
            }
            ForEach(steady(status.members), id: \.jid) { member in
                RoomMemberKeysSection(
                    env: env,
                    owner: room.owner,
                    member: member,
                    name: room.displayName(ofJID: member.jid),
                    onVerify: { model in
                        router.showModal(in: modal) { OMEMOVerifyKeysScreen(model: model) }
                    },
                    onError: { router.showStatusToast(.warning(title: $0)) }
                )
            }
        }
    }

    /// The members in the order first shown, newcomers at the end.
    private func steady(_ members: [TackyTypes.OmemoMemberKeys]) -> [TackyTypes.OmemoMemberKeys] {
        let known = Set(order)
        let fresh = members.map(\.jid).filter { !known.contains($0) }
        let byJID = Dictionary(members.map { ($0.jid, $0) }, uniquingKeysWith: { first, _ in first })
        return (order + fresh).compactMap { byJID[$0] }
    }

    private func listen(to jids: [String]) {
        for jid in jids where listened[jid] == nil {
            guard let peer = try? BareJID(jid) else { continue }
            let model = OMEMODevicesModel.shared(env: env, owner: room.owner, peer: peer)
            listened[jid] = model
            Task { await model.attach(asChat: false) }
        }
    }

    private func stopListening() {
        listened.values.forEach { $0.detach() }
        listened = [:]
    }

    private func setModernOnly(_ on: Bool) async {
        guard let api = try? env.api() else { return }
        let old = mode
        mode = on ? .modern : .auto
        do {
            try await api.omemoSetMode(room.owner.rawValue, jid: room.roomJID, mode: on ? .modern : .auto)
        } catch {
            mode = old
            let reason = XMPPError.from(error).message
            room.lastError = String(localized: "ContactInfo.modernOnly.failed", defaultValue: "Could not change the encryption: \(reason)")
        }
    }

    /// The state card's heading (encryption-info.ts `roomEncryptionTitle`).
    static func title(_ status: TackyTypes.OmemoRoomStatus?) -> String {
        guard let status else {
            return String(localized: "Omemo.state.checking", defaultValue: "Checking encryption…")
        }
        return status.enabled
            ? String(localized: "Omemo.state.on", defaultValue: "Encrypted with OMEMO")
            : String(localized: "ContactInfo.encryption.off", defaultValue: "Not encrypted")
    }
}

/// One member's keys in a group's window: their name and address with the
/// QR check, the counts, why they need attention, and their own list, read
/// through the member's shared `OMEMODevicesModel` (trust is set per device
/// with the member's JID, as in a 1:1 chat).
private struct RoomMemberKeysSection: View {
    @StateObject private var model: OMEMODevicesModel
    let member: TackyTypes.OmemoMemberKeys
    let name: String
    let onVerify: (OMEMODevicesModel) -> Void
    let onError: (String) -> Void

    init(
        env: AppEnvironment,
        owner: BareJID,
        member: TackyTypes.OmemoMemberKeys,
        name: String,
        onVerify: @escaping (OMEMODevicesModel) -> Void,
        onError: @escaping (String) -> Void
    ) {
        let peer = (try? BareJID(member.jid)) ?? owner
        _model = StateObject(wrappedValue: OMEMODevicesModel.shared(env: env, owner: owner, peer: peer))
        self.member = member
        self.name = name
        self.onVerify = onVerify
        self.onError = onError
    }

    var body: some View {
        SharedSection {
            VStack(alignment: .leading, spacing: SharedStyle.Space.x2) {
                Text(String(localized: "Rooms.omemo.keyCounts", defaultValue: "Keys: \(member.keys), trusted: \(member.trusted)"))
                    .font(SharedStyle.Fonts.caption)
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
                if member.attention {
                    Text(Self.attention(member))
                        .font(SharedStyle.Fonts.caption)
                        .foregroundStyle(SharedStyle.Colors.Status.orange)
                }
            }
            SharedOMEMOTrustList(model: model, onError: onError)
        } header: {
            HStack {
                Text(name == member.jid ? name : "\(name) · \(member.jid)")
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer()
                Button {
                    onVerify(model)
                } label: {
                    Image(systemName: "qrcode.viewfinder")
                        .font(SharedStyle.Fonts.glyph)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(String(localized: "Omemo.keys.verifyQR", defaultValue: "Verify keys with a QR code"))
            }
        }
    }

    /// Why a member needs attention (encryption-info.ts `memberAttention`).
    static func attention(_ member: TackyTypes.OmemoMemberKeys) -> String {
        if !member.reason.isEmpty { return RoomPresentation.unreachableText(member.reason) }
        if member.compromised > 0 {
            return String(localized: "Rooms.omemo.compromised", defaultValue: "Compromised keys: \(member.compromised)")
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
