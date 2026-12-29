import SwiftfulRouting
import SwiftUI

/// Group settings for the owner (web's sheets/room-settings.ts) on the kit: the form's everyday questions as the
/// app's own rows in three sections, the group, who can join, in the group, then the rest of the server's form under
/// More settings (`RoomConfigLayout`). Save in the bar sends the changed answers, asking first where they take the
/// group out of encryption's reach; leaving unsaved cancels the form on the server.
struct RoomEditScreen: View {
    @Environment(\.router) private var router
    @EnvironmentObject private var env: AppEnvironment
    @ObservedObject var room: RoomViewModel

    @State private var form: DataForm?
    @State private var values: [String: [String]] = [:]
    @State private var original: [String: [String]] = [:]
    @State private var loadError: String?
    @State private var isSaving = false
    @State private var showsAll = false
    @State private var confirmsEncryptionLoss = false
    @State private var saved = false

    var body: some View {
        KitForm {
            if let form {
                let layout = RoomConfigLayout.split(form)
                ForEach(RoomConfigLayout.Group.allCases, id: \.self) { group in
                    let rows = layout.common.filter { $0.spec.group == group }
                    if !rows.isEmpty {
                        Section {
                            ForEach(rows) { row(for: $0, in: form) }
                        } header: {
                            KitSectionTitle(text: title(of: group))
                        } footer: {
                            if group == .access, losesEncryption {
                                KitSectionNote(text: Self.encryptionLossMessage, isProblem: true)
                            }
                        }
                    }
                }
                let rest = layout.rest.filter { !$0.isHidden && !$0.variable.isEmpty || $0.type == "fixed" }
                if !rest.isEmpty {
                    Section {
                        DisclosureGroup(isExpanded: $showsAll) {
                            DataFormFieldsView(fields: layout.rest, values: $values)
                        } label: {
                            Text(String(localized: "Rooms.settings.more", defaultValue: "More settings"))
                                .font(SharedStyle.Fonts.body)
                        }
                    }
                }
            } else if let loadError {
                KitFormError(text: loadError)
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
            }
        }
        .listSectionSpacing(.compact)
        .scrollContentBackground(.hidden)
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
        .disabled(isSaving)
        .kitPageChrome(String(localized: "Rooms.people.settings", defaultValue: "Group settings")) {
            if isSaving {
                ProgressView()
                    .frame(minWidth: SharedStyle.Size.hitTarget, minHeight: SharedStyle.Size.hitTarget)
            } else {
                KitBarTextButton(title: String(localized: "Rooms.save", defaultValue: "Save"), isProminent: true, isEnabled: form != nil && values != original) {
                    if losesEncryption {
                        confirmsEncryptionLoss = true
                    } else {
                        save()
                    }
                }
            }
        }
        .task { await load() }
        .onDisappear {
            guard !saved, form != nil, let api = try? env.api() else { return }
            let owner = room.owner.rawValue
            let jid = room.roomJID
            Task { try? await api.mucCancelConfig(owner, jid: jid) }
        }
        .alert(String(localized: "Rooms.edit.encryption.title", defaultValue: "Encryption will be turned off"), isPresented: $confirmsEncryptionLoss) {
            Button(.globalCancel, role: .cancel) {}
            Button(String(localized: "Rooms.save", defaultValue: "Save"), role: .destructive) { save() }
        } message: {
            Text(Self.encryptionLossMessage)
        }
    }

    private static var encryptionLossMessage: String {
        String(localized: "Rooms.edit.encryption.message", defaultValue: "An open or anonymous group cannot be end-to-end encrypted. New messages will go out unencrypted")
    }

    private func title(of group: RoomConfigLayout.Group) -> String {
        switch group {
        case .about: String(localized: "Rooms.settings.group", defaultValue: "Group")
        case .access: String(localized: "Rooms.settings.access", defaultValue: "Who can join")
        case .inside: String(localized: "Rooms.settings.inside", defaultValue: "In the group")
        }
    }

    @ViewBuilder
    private func row(for common: RoomConfigLayout.Common, in form: DataForm) -> some View {
        let variable = common.field.variable
        switch common.spec.kind {
        case .toggle:
            KitToggleRow(title: common.spec.title, subtitle: common.spec.subtitle, isOn: flag(variable))
            if variable == RoomConfigLayout.passwordFlagVariable, flag(variable).wrappedValue,
               RoomConfigForm.value(form, RoomConfigLayout.secretVariable) != nil {
                SecureField(String(localized: "Rooms.join.password", defaultValue: "Password"), text: binding(RoomConfigLayout.secretVariable))
                    .font(SharedStyle.Fonts.body)
            }

        case .text:
            VStack(alignment: .leading, spacing: SharedStyle.Space.x2) {
                Text(common.spec.title)
                    .font(SharedStyle.Fonts.subheadline)
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
                TextField(common.spec.title, text: binding(variable), axis: .vertical)
                    .font(SharedStyle.Fonts.body)
                    .lineLimit(1...4)
            }

        case .choice where common.field.options.isEmpty:
            LabeledContent {
                TextField(common.spec.title, text: binding(variable))
                    .multilineTextAlignment(.trailing)
                    .keyboardType(variable == "muc#roomconfig_maxusers" ? .numberPad : .default)
            } label: {
                Text(common.spec.title)
                    .font(SharedStyle.Fonts.body)
            }

        case .choice:
            let selection = values[variable]?.first ?? ""
            KitPickerRow(
                title: common.spec.title,
                value: common.field.options.first { $0.value == selection }
                    .map { RoomConfigLayout.optionLabel(variable: variable, option: $0) } ?? selection,
                selection: binding(variable),
                leading: { EmptyView() },
                options: {
                    ForEach(common.field.options, id: \.value) { option in
                        Text(RoomConfigLayout.optionLabel(variable: variable, option: option)).tag(option.value)
                    }
                }
            )
        }
    }

    private func flag(_ variable: String) -> Binding<Bool> {
        Binding(
            get: { RoomConfigForm.booleanWord(values[variable]?.first ?? "0") == "1" },
            set: { values[variable] = [$0 ? "1" : "0"] }
        )
    }

    private func binding(_ variable: String) -> Binding<String> {
        Binding(get: { values[variable]?.first ?? "" }, set: { values[variable] = [$0] })
    }

    /// the edit takes an encryption-capable group out of OMEMO's reach
    private var losesEncryption: Bool {
        guard let form else { return false }
        let before = RoomSettings(form: form)
        var after = before
        if let members = values["muc#roomconfig_membersonly"]?.first { after.membersOnly = RoomConfigForm.booleanWord(members) == "1" }
        if let whois = values["muc#roomconfig_whois"]?.first { after.whois = whois }
        return after.disablesEncryption(comparedTo: before)
    }

    private func load() async {
        guard form == nil, let api = try? env.api() else { return }
        do {
            let loaded = try await api.mucConfigGet(room.owner.rawValue, jid: room.roomJID)
            form = loaded
            values = DataFormFieldsView.initialValues(loaded)
            original = values
        } catch {
            loadError = XMPPError.from(error).message
        }
    }

    private func save() {
        guard let form, let api = try? env.api() else { return }
        let changed = values.filter { original[$0.key] != $0.value }
        let submission = RoomConfigForm.submission(from: form, values: changed)
        // left on, messages here would fail, not go out unencrypted
        let turnsEncryptionOff = losesEncryption && room.state.omemo?.offered != false
        isSaving = true
        Task {
            do {
                try await api.mucSetConfig(room.owner.rawValue, jid: room.roomJID, form: submission.form)
                if turnsEncryptionOff { await room.setEncryption(false) }
                saved = true
                router.showStatusToast(.normal(iconName: "checkmark", title: String(localized: "Rooms.edit.saved", defaultValue: "Saved")))
                router.dismissScreen()
            } catch {
                router.showStatusToast(.warning(title: XMPPError.from(error).message))
            }
            isSaving = false
        }
    }
}
