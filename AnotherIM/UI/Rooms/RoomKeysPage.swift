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
    @State private var verifying: RoomKeysMember?

    var body: some View {
        List {
            statusSection
            unreachableSection
            membersSection
        }
        .listStyle(.insetGrouped)
        .listSectionSpacing(.compact)
        .tint(SharedStyle.Colors.Elements.active)
        .kitBar(
            String(localized: "Omemo.keys.title", defaultValue: "OMEMO keys"),
            subtitle: room.title,
            leading: { KitBackButton { router.dismissScreen() } }
        )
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
        .sheet(item: $verifying) { member in
            OMEMOVerifyKeysScreen(model: member.model)
        }
    }

    private var status: TackyTypes.OmemoRoomStatus? {
        room.state.omemo
    }

    private var statusSection: some View {
        Section {
            let isOn = status?.enabled ?? true
            KitRow(
                title: RoomEncryptionScreen.title(status),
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
                        onVerify: { verifying = RoomKeysMember(jid: member.jid, model: model) },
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

/// a member whose keys are being checked by a qr code
struct RoomKeysMember: Identifiable {
    let jid: String
    let model: OMEMODevicesModel

    var id: String { jid }
}

/// One member's keys: the name over them with the QR check, how many are trusted and why they need attention,
/// the keys in use, the unused ones under a fold, and all of them set or the unused removed at the foot.
struct RoomMemberKeys: View {
    @ObservedObject var model: OMEMODevicesModel
    let member: TackyTypes.OmemoMemberKeys
    let name: String
    let onVerify: () -> Void
    let onError: (String) -> Void

    @State private var showsInactive = false
    @State private var confirmsClear = false
    @State private var setAll: OMEMOTrustLevel?

    var body: some View {
        let active = model.devices.filter(\.active)
        let inactive = model.devices.filter { !$0.active }
        let settable = model.devices.filter(\.hasTrustMenu).count
        Section {
            summary
            ForEach(active) { row($0) }
            if model.devices.isEmpty {
                Text(String(localized: "Omemo.devices.peerEmpty", defaultValue: "No keys seen for this contact yet"))
                    .font(SharedStyle.Fonts.subheadline)
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
            }
            if !inactive.isEmpty {
                Button {
                    showsInactive.toggle()
                } label: {
                    KitRow(
                        title: String(localized: "Omemo.devices.inactiveKeys", defaultValue: "Inactive keys"),
                        titleColor: SharedStyle.Colors.Text.sub,
                        leading: { EmptyView() },
                        trailing: {
                            Image(systemName: showsInactive ? "chevron.up" : "chevron.down")
                                .font(SharedStyle.Fonts.footnote.weight(.semibold))
                                .foregroundStyle(Color(.tertiaryLabel))
                        }
                    )
                }
                .buttonStyle(KitRowButtonStyle())
                if showsInactive {
                    ForEach(inactive) { row($0) }
                    Button {
                        confirmsClear = true
                    } label: {
                        KitRow(String(localized: "Omemo.devices.clearInactive", defaultValue: "Remove unused keys…"), titleColor: SharedStyle.Colors.Status.red)
                    }
                    .buttonStyle(KitRowButtonStyle())
                }
            }
            if settable >= 2 {
                Menu {
                    KitSystemMenu(entries: OMEMOTrustLevel.allCases.map { level in
                        .item(KitMenuItem(id: level.rawValue, title: level.title, isChecked: model.commonLevel == level) { setAll = level })
                    })
                } label: {
                    KitRow(String(localized: "Omemo.devices.setAllKeys", defaultValue: "Set all keys…"), titleColor: SharedStyle.Colors.Elements.active)
                }
            }
        } header: {
            header
        }
        .alert(String(localized: "Omemo.devices.clearInactive.title", defaultValue: "Remove unused keys?"), isPresented: $confirmsClear) {
            Button(String(localized: .globalCancel), role: .cancel) {}
            Button(String(localized: "Omemo.devices.remove", defaultValue: "Remove"), role: .destructive) {
                Task {
                    do {
                        try await model.forgetInactive()
                    } catch {
                        onError(String(localized: "Omemo.devices.clearInactive.failed", defaultValue: "The inactive devices could not be cleared"))
                    }
                }
            }
        }
        .confirmationDialog(
            setAllTitle,
            isPresented: Binding(get: { setAll != nil }, set: { if !$0 { setAll = nil } }),
            titleVisibility: .visible,
            presenting: setAll
        ) { level in
            setAllButtons(level)
        } message: { level in
            if level == .verified {
                Text(String(localized: "Omemo.devices.setAll.verifiedNote", defaultValue: "Verified means you compared each key with the person"))
            }
        }
    }

    private var header: some View {
        HStack(spacing: SharedStyle.Space.x8) {
            Text(name == member.jid ? name : "\(name) · \(member.jid)")
                .font(SharedStyle.Fonts.sectionTitle)
                .foregroundStyle(SharedStyle.Colors.Text.sub)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: onVerify) {
                Image(systemName: "qrcode.viewfinder")
                    .font(SharedStyle.Fonts.glyph)
                    .foregroundStyle(SharedStyle.Colors.Elements.active)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(String(localized: "Omemo.keys.verifyQR", defaultValue: "Verify keys with a QR code"))
        }
        .textCase(nil)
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

    private func row(_ device: OMEMODevice) -> some View {
        RoomKeyRow(
            device: device,
            onPick: { level in Task { await model.setLevel(device.id, level) } },
            onAccept: { claimed in
                Task {
                    do {
                        try await model.acceptKey(device.id, fingerprint: claimed)
                    } catch {
                        onError(String(localized: "Omemo.devices.acceptKey.failed", defaultValue: "The new key could not be accepted"))
                    }
                }
            }
        )
    }

    /// set, and where some keys were refused, set with those too
    @ViewBuilder private func setAllButtons(_ level: OMEMOTrustLevel) -> some View {
        let all = model.keysToSet(level, withRefused: true)
        let plain = model.keysToSet(level, withRefused: false)
        if !plain.isEmpty {
            Button(String(localized: "Omemo.devices.setAll.set", defaultValue: "Set")) {
                Task { await model.setAllLevel(level, withRefused: false) }
            }
        }
        if all.count > plain.count {
            let refused = all.count - plain.count
            Button(String(localized: "Omemo.devices.setAll.withRefused", defaultValue: "Set, also the \(refused) not trusted")) {
                Task { await model.setAllLevel(level, withRefused: true) }
            }
        }
        Button(String(localized: .globalCancel), role: .cancel) {}
    }

    private var setAllTitle: String {
        let word = setAll?.title ?? ""
        return String(localized: "Omemo.devices.setAll.title", defaultValue: "Set all keys to “\(word)”?")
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

/// One key: its shield, its name with #id and the versions it speaks, when it was seen, the key in colour, and
/// its trust at the end, a menu where it can be set. A key that changed shows the new one with Accept new key.
struct RoomKeyRow: View {
    let device: OMEMODevice
    let onPick: (OMEMOTrustLevel) -> Void
    let onAccept: (String) -> Void

    @State private var confirmsAccept = false

    var body: some View {
        VStack(alignment: .leading, spacing: SharedStyle.Space.x4) {
            HStack(alignment: .firstTextBaseline, spacing: SharedStyle.Space.x8) {
                Image(systemName: device.shieldSymbol)
                    .font(SharedStyle.Fonts.body)
                    .foregroundStyle(device.tone.color)
                    .accessibilityHidden(true)
                Text(device.displayName)
                    .font(SharedStyle.Fonts.body)
                    .foregroundStyle(device.label.isEmpty ? SharedStyle.Colors.Text.sub : SharedStyle.Colors.Text.main)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                trust
            }
            Text(details)
                .font(SharedStyle.Fonts.footnote)
                .foregroundStyle(SharedStyle.Colors.Text.sub)
            if device.hasKey {
                SharedOMEMOKeyGroups(fingerprint: device.fingerprint)
            } else {
                Text(String(localized: "Omemo.devices.keyPending", defaultValue: "Its key has not arrived yet"))
                    .font(SharedStyle.Fonts.footnote)
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
            }
            if case .compromised(let claimed) = device.trust, !claimed.isEmpty {
                newKey(claimed)
            }
        }
        .opacity(device.active ? 1 : SharedStyle.Dim.muted)
        .padding(.vertical, SharedStyle.Space.x4)
    }

    private var details: String {
        (["#\(device.id)"] + [device.modeWord, device.seenText()].compactMap { $0 }).joined(separator: " · ")
    }

    @ViewBuilder private var trust: some View {
        let label = Text(device.trustWord)
            .font(SharedStyle.Fonts.subheadline.weight(.semibold))
            .foregroundStyle(device.tone.color)
            .lineLimit(1)
            .fixedSize()
        if device.hasTrustMenu {
            Menu {
                KitSystemMenu(entries: OMEMOTrustLevel.allCases.map { level in
                    .item(KitMenuItem(id: level.rawValue, title: level.title, subtitle: level.subtitle, isChecked: device.level == level) {
                        if device.level != level { onPick(level) }
                    })
                })
            } label: {
                HStack(spacing: SharedStyle.Space.x2) {
                    label
                    Image(systemName: "chevron.up.chevron.down")
                        .font(SharedStyle.Fonts.caption)
                        .foregroundStyle(device.tone.color)
                }
            }
            .accessibilityLabel(String(localized: "Omemo.trust.for", defaultValue: "Trust for device \(device.id): \(device.trustWord)"))
        } else {
            label
        }
    }

    private func newKey(_ claimed: String) -> some View {
        VStack(alignment: .leading, spacing: SharedStyle.Space.x4) {
            Text(String(localized: "Omemo.devices.newKeyNote", defaultValue: "This device now uses a new key. Check it with the contact before you accept it"))
                .font(SharedStyle.Fonts.footnote)
                .foregroundStyle(SharedStyle.Colors.Status.red)
            SharedOMEMOKeyGroups(fingerprint: claimed)
            Button(String(localized: "Omemo.devices.acceptKey", defaultValue: "Accept new key")) {
                confirmsAccept = true
            }
            .buttonStyle(.borderless)
            .font(SharedStyle.Fonts.subheadline.weight(.semibold))
        }
        .alert(String(localized: "Omemo.devices.acceptKey.title", defaultValue: "Accept the new key?"), isPresented: $confirmsAccept) {
            Button(String(localized: .globalCancel), role: .cancel) {}
            Button(String(localized: "Omemo.devices.acceptKey", defaultValue: "Accept new key")) { onAccept(claimed) }
        } message: {
            Text(String(localized: "Omemo.devices.acceptKey.message", defaultValue: "Accept only after checking the fingerprint with the contact"))
        }
    }
}
