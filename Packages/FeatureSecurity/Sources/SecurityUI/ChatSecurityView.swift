import AnotherDesign
import AnotherModels
import AnotherModelsFixtures
import SecurityCore
import SwiftUI

/// A chat's encryption: the switch, the peer's devices, each opening its
/// page with its key and trust (or every member's in a room, with its OMEMO version and who stopped
/// the last send), and this device's key with the way to compare keys.
/// Pushed after the chat's details on a phone, a sheet beside the inspector.
public struct ChatSecurityView: View {
    @State private var model: ChatSecurityModel
    @State private var showsInactive = false
    @State private var confirmsOff = false
    @State private var confirmsReset = false

    public init(model: ChatSecurityModel) {
        _model = State(initialValue: model)
    }

    private var security: ChatSecurity { model.security }

    public var body: some View {
        Form {
            encryption
            if let room = security.room {
                if security.encrypted == true, !room.unreachable.isEmpty { unreachable(room) }
                members
            } else {
                devices
            }
            thisDevice
        }
        .formStyle(.grouped)
        .navigationTitle(Text("Encryption", bundle: .module))
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .disabled(model.isWorking)
        .task { await model.follow() }
        .alert(Text("Not done", bundle: .module), isPresented: Binding(get: { model.error != nil }, set: { if !$0 { model.error = nil } })) {
            Button(role: .cancel) {} label: { Text("OK", bundle: .module) }
        } message: {
            Text(verbatim: model.error ?? "")
        }
        .alert(Text("Turn encryption off?", bundle: .module), isPresented: $confirmsOff) {
            Button(role: .cancel) {} label: { Text("Cancel", bundle: .module) }
            Button(role: .destructive) { Task { await model.setEncrypted(false) } } label: { Text("Turn Off", bundle: .module) }
        } message: {
            Text("New messages in this chat go out unencrypted.", bundle: .module)
        }
        .confirmationDialog(Text("Reset sessions?", bundle: .module), isPresented: $confirmsReset, titleVisibility: .visible) {
            Button(role: .destructive) { Task { await model.resetSessions() } } label: { Text("Reset Sessions", bundle: .module) }
        } message: {
            Text("New sessions are made with each of their devices. Trust stays as it is. Do this when their messages cannot be decrypted.", bundle: .module)
        }
    }

    // MARK: The switch

    private var encryption: some View {
        Section {
            Label { summary } icon: { Image(systemName: statusSymbol).foregroundStyle(statusTone) }
            if security.room?.eligible ?? true, let on = security.encrypted {
                Toggle(isOn: Binding(get: { on }, set: { next in
                    if next { Task { await model.setEncrypted(true) } } else { confirmsOff = true }
                })) {
                    Text("Encrypt messages", bundle: .module)
                }
                .accessibilityIdentifier("security.encrypt")
            }
            if let room = security.room, room.eligible, let mode = room.mode {
                Picker(selection: Binding(get: { mode }, set: { next in Task { await model.setMode(next) } })) {
                    Text("Automatic", bundle: .module).tag(EncryptionMode.auto)
                    Text("OMEMO 2 only", bundle: .module).tag(EncryptionMode.modern)
                    Text("OMEMO 0.3 only", bundle: .module).tag(EncryptionMode.legacy)
                } label: {
                    Text("Version", bundle: .module)
                }
                .accessibilityIdentifier("security.mode")
            }
        } footer: {
            if security.room != nil {
                Text("The server still sees who is in the group, when messages are sent and how big they are, and the group's name, topic and picture.", bundle: .module)
            } else {
                Text("Messages are end-to-end encrypted with OMEMO for the devices you trust. Turned off, they go in plain text.", bundle: .module)
            }
        }
    }

    private var summary: Text {
        if let room = security.room {
            if !room.eligible {
                return room.obstacles.reduce(Text("End-to-end encryption is not available in this group.", bundle: .module)) { line, obstacle in
                    line + Text(verbatim: " ") + obstacleText(obstacle)
                }
            }
            if model.status == .encrypted, room.partialMembers {
                return Text("Encrypted for \(room.memberCount) members. The server did not give the whole member list: some members may not be able to read your messages.", bundle: .module)
            }
        }
        switch model.status {
        case .loading: return Text("Checking…", bundle: .module)
        case .disabled: return Text("Messages are not encrypted.", bundle: .module)
        case .noDevices: return Text("They have no device with encryption yet, so nothing can be sent encrypted.", bundle: .module)
        case .review: return Text("New keys wait for your decision.", bundle: .module)
        case .encrypted: return security.room.map { Text("Encrypted for \($0.memberCount) members.", bundle: .module) } ?? Text("Messages are end-to-end encrypted.", bundle: .module)
        }
    }

    private func obstacleText(_ obstacle: RoomEncryption.Obstacle) -> Text {
        switch obstacle {
        case .unknown: Text("The group has not said what it is yet.", bundle: .module)
        case .notMembersOnly: Text("Anyone may join, so its readers are not known.", bundle: .module)
        case .anonymous: Text("It hides its members' addresses.", bundle: .module)
        }
    }

    private var statusSymbol: String {
        switch model.status {
        case .loading: "ellipsis"
        case .disabled: "lock.open"
        case .noDevices, .review: "exclamationmark.shield"
        case .encrypted: "lock.fill"
        }
    }

    private var statusTone: Color {
        switch model.status {
        case .loading, .disabled: .secondary
        case .noDevices, .review: .warning
        case .encrypted: .positive
        }
    }

    // MARK: A contact's devices

    @ViewBuilder private var devices: some View {
        Section {
            ForEach(model.devices) { device in row(device) }
            if model.devices.isEmpty {
                // A row from the start: an empty section has no views, and so no task.
                Text(!model.isLoaded ? "Reading their keys…" : model.inactive.isEmpty ? "No keys seen for this contact yet." : "None of their devices is in use now.", bundle: .module).foregroundStyle(.secondary)
            }
        } header: {
            DevicesHeader(title: Text("Their devices", bundle: .module), devices: model.devices) { choice in Task { await model.setAll(choice) } }
        } footer: {
            Text("Compare a fingerprint with the one their device shows before you trust it.", bundle: .module)
        }
        if !model.inactive.isEmpty {
            Section {
                DisclosureGroup(isExpanded: $showsInactive) {
                    ForEach(model.inactive) { device in row(device) }
                } label: {
                    Text("\(model.inactive.count) inactive devices", bundle: .module)
                }
            }
        }
        if !security.devices.isEmpty {
            Section {
                Button(role: .destructive) { confirmsReset = true } label: {
                    Label { Text("Reset Sessions", bundle: .module) } icon: { Image(systemName: "arrow.triangle.2.circlepath") }
                }
                .accessibilityIdentifier("security.reset")
            }
        }
    }

    private func row(_ device: KeyDevice) -> some View {
        DeviceRow(device: device, actions: DeviceActions(
            latest: { id in model.security.devices.first { $0.id == id } },
            pick: { device, choice in Task { await model.setTrust(device, choice) } },
            accept: { device in Task { await model.acceptKey(device) } },
            compare: security.room == nil ? model : nil
        ))
    }

    // MARK: A room's members

    private func unreachable(_ room: RoomEncryption) -> some View {
        Section {
            ForEach(room.unreachable, id: \.jid) { member in
                LabeledContent {
                    unreachableText(member.reason)
                } label: {
                    Text(verbatim: member.jid)
                }
            }
        } header: {
            Text("The last message was not sent", bundle: .module)
        }
    }

    private func unreachableText(_ reason: String) -> Text {
        switch reason {
        case "no_devices": Text("No device with encryption", bundle: .module)
        case "no_common_profile": Text("Another encryption version", bundle: .module)
        case "no_usable_device": Text("Trust one of their keys", bundle: .module)
        case "downgrade": Text("A device stopped announcing OMEMO 2", bundle: .module)
        default: Text(verbatim: reason)
        }
    }

    @ViewBuilder private var members: some View {
        ForEach(model.members) { member in
            Section {
                ForEach(member.devices) { device in row(device) }
                if member.devices.isEmpty {
                    Text("No keys seen for them yet.", bundle: .module).foregroundStyle(.secondary)
                }
            } header: {
                HStack {
                    Text(verbatim: member.jid)
                    if member.needsReview {
                        Image(systemName: "exclamationmark.shield").foregroundStyle(.warning)
                            .accessibilityLabel(Text("Needs your decision", bundle: .module))
                    }
                }
            }
        }
        if model.members.isEmpty {
            Section {
                Text(model.isLoaded ? "No member has keys yet." : "Reading the members' keys…", bundle: .module).foregroundStyle(.secondary)
            }
        }
    }

    // MARK: This device

    private var thisDevice: some View {
        Section {
            OwnDeviceRow(own: security.own) { EmptyView() }
            if model.ownCode != nil, security.room == nil {
                NavigationLink {
                    KeyCompareView(model: model)
                } label: {
                    Label { Text("Compare Keys", bundle: .module) } icon: { Image(systemName: "qrcode") }
                }
                .accessibilityIdentifier("security.compare")
            }
        } header: {
            Text("This device", bundle: .module)
        } footer: {
            Text("They see this fingerprint for this device. Compare it with what their device shows.", bundle: .module)
        }
    }
}

#Preview("Contact") {
    NavigationStack {
        ChatSecurityView(model: ChatSecurityModel(chat: ChatID(account: Fixtures.account, jid: "alice.smith@example.org"), client: .fixture()))
    }
}

#Preview("Group") {
    NavigationStack {
        ChatSecurityView(model: ChatSecurityModel(chat: ChatID(account: Fixtures.account, jid: "hiking.club@conference.example.org"), client: .fixture()))
    }
}
