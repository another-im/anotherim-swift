import SwiftfulRouting
import SwiftUI

/// A group's security (GROUPCHATS-SPEC.md §4): what OMEMO can do in the room
/// and why, the switch, the OMEMO mode, the send that was stopped and by
/// whom, and every member's devices with their trust.
struct RoomEncryptionScreen: View {
    @Environment(\.router) private var router
    @EnvironmentObject private var env: AppEnvironment
    @ObservedObject var room: RoomViewModel

    @State private var rows: [OmemoTrustRow] = []
    @State private var mode: TackyTypes.OmemoMode?
    @State private var isLoading = true
    @State private var confirmsOff = false

    var body: some View {
        Form {
            statusSection
            if let status = room.state.omemo, !status.unreachable.isEmpty, status.enabled {
                Section(String(localized: "Rooms.omemo.blocked", defaultValue: "The last message was not sent")) {
                    ForEach(status.unreachable, id: \.jid) { member in
                        VStack(alignment: .leading) {
                            Text(room.displayName(ofJID: member.jid))
                            Text(RoomPresentation.unreachableText(member.reason))
                                .font(SharedStyle.Fonts.body4)
                                .foregroundStyle(SharedStyle.Colors.Text.sub)
                        }
                    }
                }
            }
            ForEach(members, id: \.self) { member in
                Section(room.displayName(ofJID: member)) {
                    ForEach(rows.filter { $0.jid == member }) { row in
                        let device = OMEMODevice(row)
                        SharedOMEMODeviceView(device: device, isWorking: false) { choice in
                            Task { await setTrust(member, row.device, choice) }
                        }
                        if case .compromised = device.trust {
                            Button(String(localized: "Rooms.omemo.accept", defaultValue: "Accept the new key")) {
                                Task { await accept(member, row.device, row.newFingerprint) }
                            }
                        }
                    }
                }
            }
            if isLoading {
                ProgressView()
            }
            Section {
                Text(String(localized: "Rooms.omemo.metadata", defaultValue: "The server still sees who is in the group, when messages are sent, their size, and the group's name, topic and picture: those are not encrypted."))
                    .font(SharedStyle.Fonts.body4)
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
            }
        }
        .sharedTopBar(
            title: String(localized: .omemoSecurityTitle),
            leading: {
                SharedTopBarButton(image: Image(systemName: "chevron.left")) { router.dismissScreen() }
            }
        )
        .task {
            await room.start()
            await load()
        }
        .onDisappear { room.stop() }
        .alert(String(localized: "Rooms.omemo.off.title", defaultValue: "Turn encryption off?"), isPresented: $confirmsOff) {
            Button(.globalCancel, role: .cancel) {}
            Button(String(localized: "Rooms.omemo.off", defaultValue: "Turn off"), role: .destructive) {
                Task { await room.setEncryption(false) }
            }
        } message: {
            Text(String(localized: "Rooms.omemo.off.message", defaultValue: "New messages in this group will go out unencrypted."))
        }
        .onChange(of: room.lastError) { _, error in
            guard let error else { return }
            router.showStatusToast(.warning(title: error))
            room.lastError = nil
        }
    }

    private var statusSection: some View {
        Section {
            Text(RoomPresentation.encryptionSummary(room.state.omemo))
            if let status = room.state.omemo, status.eligible {
                Toggle(String(localized: "Rooms.omemo.toggle", defaultValue: "End-to-end encryption"), isOn: Binding(
                    get: { status.enabled },
                    set: { on in
                        if on {
                            Task { await room.setEncryption(true) }
                        } else {
                            confirmsOff = true
                        }
                    }
                ))
                if let mode {
                    Picker(String(localized: "Rooms.omemo.mode", defaultValue: "OMEMO version"), selection: Binding(
                        get: { mode },
                        set: { next in Task { await setMode(next) } }
                    )) {
                        Text(String(localized: "Rooms.omemo.mode.auto", defaultValue: "Automatic")).tag(TackyTypes.OmemoMode.auto)
                        Text(String(localized: "Rooms.omemo.mode.legacy", defaultValue: "OMEMO 0.3")).tag(TackyTypes.OmemoMode.legacy)
                        Text(String(localized: "Rooms.omemo.mode.modern", defaultValue: "OMEMO 2")).tag(TackyTypes.OmemoMode.modern)
                    }
                }
            }
        }
    }

    /// The members whose devices are listed, in the room's order of the list.
    private var members: [String] {
        var seen = Set<String>()
        return rows.map(\.jid).filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    private func load() async {
        guard let api = try? env.api() else { return }
        isLoading = true
        rows = (try? await api.omemoTrustList(room.owner.rawValue, jid: room.roomJID)) ?? []
        mode = try? await api.omemoMode(room.owner.rawValue, jid: room.roomJID)
        isLoading = false
    }

    private func setTrust(_ member: String, _ device: Int, _ choice: OMEMOTrustChoice) async {
        guard let api = try? env.api() else { return }
        await api.omemoTrust(room.owner.rawValue, jid: member, device: device, state: choice.rawValue)
        await load()
    }

    private func accept(_ member: String, _ device: Int, _ fingerprint: String) async {
        guard let api = try? env.api() else { return }
        do {
            try await api.omemoAcceptIdentity(room.owner.rawValue, jid: member, device: device, fingerprint: fingerprint)
        } catch {
            room.lastError = XMPPError.from(error).message
        }
        await load()
    }

    private func setMode(_ next: TackyTypes.OmemoMode) async {
        guard let api = try? env.api() else { return }
        do {
            try await api.omemoSetMode(room.owner.rawValue, jid: room.roomJID, mode: next)
            mode = next
        } catch {
            room.lastError = XMPPError.from(error).message
        }
    }
}
