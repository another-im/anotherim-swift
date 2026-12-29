import SwiftfulRouting
import SwiftUI

/// A group's OMEMO keys (web's encryption-info.ts `#renderRoom`) on the kit: encrypted, off, or why it cannot be
/// (members-only and non-anonymous are needed), with Only devices with modern encryption while it is encrypted; who
/// stopped the last send that failed; then every member's keys, each member's own section with Verify. Every
/// member's keys are heard while the page is open, not only those whose sections are drawn (plan item 32). The
/// switch is the padlock's long press, as for a contact; a group that can no longer be encrypted has its way out here too.
struct RoomEncryptionScreen: View {
    @Environment(\.router) private var router
    @EnvironmentObject private var env: AppEnvironment
    @ObservedObject var room: RoomViewModel

    @State private var mode: TackyTypes.OmemoMode?
    /// the members in the order first shown, so trusting a member's keys does not move their section under the finger
    @State private var order: [String] = []
    /// every member's keys heard while the window is open, not only while their card is on screen
    @State private var listened: [String: OMEMODevicesModel] = [:]
    /// here, not in the member's section: that goes when they leave
    @State private var verified: VerifiedMember?
    @State private var confirmsEncryptionOff = false

    struct VerifiedMember: Identifiable {
        let reader: VerifyCodeReader
        let name: String

        var id: ObjectIdentifier { reader.id }
    }

    init(room: RoomViewModel, verified: VerifiedMember? = nil) {
        self.room = room
        _verified = State(initialValue: verified)
    }

    var body: some View {
        KitForm {
            statusSection
            unreachableSection
            membersSection
        }
        .listSectionSpacing(.compact)
        .scrollContentBackground(.hidden)
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
        .kitPageChrome(
            bridge == nil ? String(localized: "Omemo.keys.title", defaultValue: "OMEMO keys") : String(localized: .omemoSecurityTitle),
            subtitle: room.title
        )
        .sharedSheet(item: $verified) { VerifySheet(subject: .contact($0.reader, name: $0.name)) }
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

    /// the bridge the group goes through, as a contact's page names it (`OMEMOKeysScreen`)
    private var bridge: ChatNetwork? {
        guard status?.eligible != true, status?.isHeld != true else { return nil }
        return GatewayDomains.shared.knownNetwork(of: room.roomJID, acc: room.owner.rawValue).flatMap { $0.readsMessages ? $0 : nil }
    }

    @ViewBuilder private var statusSection: some View {
        if let bridge {
            Section {
                KitRow(title: OMEMOChatWords.bridged, subtitle: OMEMOChatWords.bridge(bridge, at: room.room.domain)) {
                    KitIconTile(systemImage: "lock.open", tint: SharedStyle.Colors.Status.notEncrypted)
                } trailing: {
                    EmptyView()
                }
            }
        } else {
            keysStatusSection
        }
    }

    private var keysStatusSection: some View {
        Section {
            let isPending = status?.isPending == true
            let isHeld = status?.isHeld == true
            let isOn = !isHeld && status?.enabled ?? true
            KitRow(title: Self.title(status), subtitle: RoomPresentation.encryptionSummary(status)) {
                KitIconTile(
                    systemImage: isPending ? "clock" : isHeld ? "lock.trianglebadge.exclamationmark" : isOn ? "lock" : "lock.open",
                    tint: isPending ? Color(.systemGray) : isOn ? Color(.systemGreen) : Color(.systemOrange)
                )
            } trailing: {
                EmptyView()
            }
            if isHeld {
                KitActionRow(title: OMEMOChatWords.turnOff, systemImage: "lock.open") { confirmsEncryptionOff = true }
                    .encryptionOffDialog(isPresented: $confirmsEncryptionOff, room: room.state) {
                        Task { await room.setEncryption(false) }
                    }
            } else if status?.enabled == true {
                KitToggleRow(
                    title: String(localized: "Omemo.modernOnly.title", defaultValue: "Only devices with modern encryption"),
                    subtitle: String(localized: "Rooms.modernOnly.subtitle", defaultValue: "Older apps won’t read your messages"),
                    systemImage: "lock.shield",
                    tint: Color(.systemGreen),
                    isOn: Binding(get: { mode == .modern }, set: { on in Task { await setModernOnly(on) } })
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

    /// Members' devices: what needs attention, then a section per member
    @ViewBuilder private var membersSection: some View {
        if let status, status.eligible {
            KitSection(
                title: String(localized: "Rooms.omemo.membersDevices", defaultValue: "Members' devices"),
                note: String(localized: "Omemo.keys.hint", defaultValue: "Compare keys before marking one verified. Tap a key to copy")
            ) {
                if status.attention > 0 {
                    Text(String(localized: "Rooms.omemo.attention", defaultValue: "Need attention: \(status.attention)"))
                        .font(SharedStyle.Fonts.body)
                        .foregroundStyle(SharedStyle.Colors.Status.orange)
                }
                if status.members.isEmpty {
                    Text(String(localized: "Rooms.omemo.noMembers", defaultValue: "No other members are known yet"))
                        .font(SharedStyle.Fonts.body)
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                }
            }
            ForEach(steady(status.members), id: \.jid) { member in
                RoomMemberKeysSection(
                    env: env,
                    owner: room.owner,
                    member: member,
                    name: room.displayName(ofJID: member.jid),
                    onVerify: { verified = VerifiedMember(reader: VerifyCodeReader(model: $0), name: room.displayName(ofJID: member.jid)) },
                    onError: { router.showStatusToast(.warning(title: $0)) }
                )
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
            room.lastError = String(localized: "Omemo.modernOnly.failed", defaultValue: "Could not change the encryption: \(reason)")
        }
    }

    /// the state's heading (web's `roomEncryptionTitle`)
    static func title(_ status: TackyTypes.OmemoRoomStatus?) -> String {
        guard let status, !status.isPending else {
            return String(localized: "Omemo.state.checking", defaultValue: "Checking encryption…")
        }
        if status.isHeld { return RoomPresentation.heldLine }
        return status.enabled
            ? String(localized: "Omemo.state.on", defaultValue: "Encrypted with OMEMO")
            : String(localized: "ContactInfo.encryption.off", defaultValue: "Not encrypted")
    }
}

/// One member's keys: their name and address in the heading, the counts and why they need attention, Verify,
/// then their own keys, through the member's shared model.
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
        Section {
            VStack(alignment: .leading, spacing: SharedStyle.Space.x2) {
                Text(String(localized: "Rooms.omemo.keyCounts", defaultValue: "Keys: \(member.keys), trusted: \(member.trusted)"))
                    .font(SharedStyle.Fonts.subheadline)
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
                if member.attention {
                    Text(Self.attention(member))
                        .font(SharedStyle.Fonts.subheadline)
                        .foregroundStyle(SharedStyle.Colors.Status.orange)
                }
            }
            KitActionRow(title: String(localized: "OwnVerify.verify", defaultValue: "Verify"), systemImage: "qrcode.viewfinder") {
                onVerify(model)
            }
            SharedOMEMOTrustList(model: model, onError: onError)
        } header: {
            KitSectionTitle(text: name == member.jid ? name : "\(name) · \(member.jid)")
                .lineLimit(1)
                .truncationMode(.middle)
        }
    }

    /// why a member needs attention (web's `memberAttention`)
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
