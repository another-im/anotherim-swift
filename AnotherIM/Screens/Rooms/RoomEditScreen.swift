import SwiftfulRouting
import SwiftUI
import UIKit

/// Every field of a XEP-0004 form, answers kept as `var` → values: the
/// owner form's "All server settings" and a CAPTCHA (GROUPCHATS-SPEC.md §5.7).
struct DataFormFieldsView: View {
    let fields: [DataFormField]
    @Binding var values: [String: [String]]
    /// CAPTCHA images by `cid`.
    var images: [String: UIImage] = [:]

    var body: some View {
        ForEach(fields.filter { !$0.isHidden && !$0.variable.isEmpty || $0.type == "fixed" }) { field in
            fieldView(field)
        }
    }

    @ViewBuilder
    private func fieldView(_ field: DataFormField) -> some View {
        let title = field.label.isEmpty ? field.variable : field.label
        VStack(alignment: .leading, spacing: 4) {
            if !field.mediaCID.isEmpty, let image = images[field.mediaCID] {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(maxHeight: 120)
                    .accessibilityLabel(title)
            }
            switch field.type {
            case "fixed":
                Text(field.values.joined(separator: "\n"))
                    .font(SharedStyle.Fonts.body3)
                    .foregroundStyle(SharedStyle.Colors.Text.sub)

            case "boolean":
                Toggle(title, isOn: Binding(
                    get: { RoomConfigForm.booleanWord(values[field.variable]?.first ?? "0") == "1" },
                    set: { values[field.variable] = [$0 ? "1" : "0"] }
                ))

            case "list-single":
                Picker(title, selection: Binding(
                    get: { values[field.variable]?.first ?? "" },
                    set: { values[field.variable] = [$0] }
                )) {
                    ForEach(field.options, id: \.value) { option in
                        Text(option.label.isEmpty ? option.value : option.label).tag(option.value)
                    }
                }

            case "list-multi":
                VStack(alignment: .leading) {
                    Text(title)
                    ForEach(field.options, id: \.value) { option in
                        Toggle(option.label.isEmpty ? option.value : option.label, isOn: Binding(
                            get: { values[field.variable]?.contains(option.value) ?? false },
                            set: { on in
                                var chosen = values[field.variable] ?? []
                                chosen.removeAll { $0 == option.value }
                                if on { chosen.append(option.value) }
                                values[field.variable] = chosen
                            }
                        ))
                    }
                }

            case "text-multi", "jid-multi":
                VStack(alignment: .leading) {
                    Text(title)
                    TextField(title, text: Binding(
                        get: { (values[field.variable] ?? []).joined(separator: "\n") },
                        set: { values[field.variable] = $0.split(whereSeparator: \.isNewline).map(String.init) }
                    ), axis: .vertical)
                    .textInputAutocapitalization(.never)
                }

            case "text-private":
                SecureField(title, text: single(field))

            default:
                TextField(title, text: single(field))
                    .textInputAutocapitalization(field.type == "jid-single" ? .never : .sentences)
            }
            if !field.description.isEmpty {
                Text(field.description)
                    .font(SharedStyle.Fonts.body4)
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
            }
        }
    }

    private func single(_ field: DataFormField) -> Binding<String> {
        Binding(
            get: { values[field.variable]?.first ?? "" },
            set: { values[field.variable] = [$0] }
        )
    }

    /// A form's current answers, as the fields carry them.
    static func initialValues(_ form: DataForm) -> [String: [String]] {
        var out: [String: [String]] = [:]
        for field in form.fields where !field.variable.isEmpty {
            out[field.variable] = field.values
        }
        return out
    }
}

/// "Edit group" (owner): the human-sized settings, then every field the
/// server has; saving submits the form, leaving cancels it.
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
        Form {
            if let form {
                friendlySection(form)
                Section {
                    DisclosureGroup(String(localized: "Rooms.edit.all", defaultValue: "All server settings"), isExpanded: $showsAll) {
                        DataFormFieldsView(fields: form.fields, values: $values)
                    }
                }
            } else if let loadError {
                Text(loadError).foregroundStyle(SharedStyle.Colors.Status.red)
            } else {
                ProgressView()
            }
        }
        .disabled(isSaving)
        .sharedTopBar(
            title: String(localized: "Rooms.edit", defaultValue: "Edit group"),
            leading: {
                SharedTopBarButton(image: Image(systemName: "chevron.left")) { router.dismissScreen() }
            },
            trailing: {
                Button(String(localized: "Rooms.save", defaultValue: "Save")) {
                    if losesEncryption {
                        confirmsEncryptionLoss = true
                    } else {
                        save()
                    }
                }
                .disabled(form == nil || values == original || isSaving)
            }
        )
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
            Text(String(localized: "Rooms.edit.encryption.message", defaultValue: "An open or anonymous group cannot be end-to-end encrypted. New messages will go out unencrypted."))
        }
    }

    @ViewBuilder
    private func friendlySection(_ form: DataForm) -> some View {
        Section {
            textRow("muc#roomconfig_roomname", String(localized: "Rooms.new.name", defaultValue: "Group name"), form)
            textRow("muc#roomconfig_roomdesc", String(localized: "Rooms.new.description", defaultValue: "Description (optional)"), form)
            flagRow("muc#roomconfig_membersonly", String(localized: "Rooms.edit.membersOnly", defaultValue: "Invited people only"), form)
            flagRow("muc#roomconfig_publicroom", String(localized: "Rooms.edit.public", defaultValue: "Listed in the directory"), form)
            if RoomConfigForm.value(form, "muc#roomconfig_whois") != nil {
                Picker(String(localized: "Rooms.edit.whois", defaultValue: "Who sees addresses"), selection: binding("muc#roomconfig_whois")) {
                    Text(String(localized: "Rooms.edit.whois.moderators", defaultValue: "Moderators")).tag("moderators")
                    Text(String(localized: "Rooms.edit.whois.anyone", defaultValue: "Everyone")).tag("anyone")
                }
            }
            flagRow("muc#roomconfig_moderatedroom", String(localized: "Rooms.edit.moderated", defaultValue: "Only people with a voice may write"), form)
            flagRow("muc#roomconfig_allowinvites", String(localized: "Rooms.edit.allowInvites", defaultValue: "Members may invite"), form)
            flagRow("muc#roomconfig_changesubject", String(localized: "Rooms.edit.changeSubject", defaultValue: "Members may change the topic"), form)
            flagRow("muc#roomconfig_passwordprotectedroom", String(localized: "Rooms.edit.passwordProtected", defaultValue: "Needs a password"), form)
            if RoomConfigForm.booleanWord(values["muc#roomconfig_passwordprotectedroom"]?.first ?? "0") == "1",
               RoomConfigForm.value(form, "muc#roomconfig_roomsecret") != nil {
                SecureField(String(localized: "Rooms.join.password", defaultValue: "Password"), text: binding("muc#roomconfig_roomsecret"))
            }
        } footer: {
            if losesEncryption {
                Text(String(localized: "Rooms.edit.encryption.message", defaultValue: "An open or anonymous group cannot be end-to-end encrypted. New messages will go out unencrypted."))
                    .foregroundStyle(SharedStyle.Colors.Status.orange)
            }
        }
    }

    @ViewBuilder
    private func textRow(_ variable: String, _ title: String, _ form: DataForm) -> some View {
        if RoomConfigForm.value(form, variable) != nil {
            TextField(title, text: binding(variable))
        }
    }

    @ViewBuilder
    private func flagRow(_ variable: String, _ title: String, _ form: DataForm) -> some View {
        if RoomConfigForm.value(form, variable) != nil {
            Toggle(title, isOn: Binding(
                get: { RoomConfigForm.booleanWord(values[variable]?.first ?? "0") == "1" },
                set: { values[variable] = [$0 ? "1" : "0"] }
            ))
        }
    }

    private func binding(_ variable: String) -> Binding<String> {
        Binding(get: { values[variable]?.first ?? "" }, set: { values[variable] = [$0] })
    }

    /// The edit takes an encryption-capable room out of OMEMO's reach.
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
        isSaving = true
        Task {
            do {
                try await api.mucSetConfig(room.owner.rawValue, jid: room.roomJID, form: submission.form)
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

/// A room's CAPTCHA (XEP-0158): the form, its pictures, Send or Cancel.
struct RoomCaptchaSheet: View {
    @Environment(\.dismiss) private var dismiss
    let challenge: TackyTypes.CaptchaChallengeEvent
    let onAnswer: (TackyArgs) -> Void
    let onCancel: () -> Void

    @State private var values: [String: [String]] = [:]

    private var form: DataForm { DataForm(challenge.form.raw) }

    var body: some View {
        NavigationStack {
            Form {
                if !challenge.text.isEmpty {
                    Text(challenge.text)
                }
                DataFormFieldsView(fields: form.fields, values: $values, images: images)
            }
            .navigationTitle(String(localized: "Rooms.captcha.title", defaultValue: "Prove you are human"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: .globalCancel)) {
                        onCancel()
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "Rooms.captcha.send", defaultValue: "Send")) {
                        var args: TackyArgs = [:]
                        for field in form.fields where !field.variable.isEmpty && !field.isHidden {
                            let answer = values[field.variable] ?? []
                            args[field.variable] = field.isMulti ? .array(answer.map(JSONValue.string)) : .string(answer.first ?? "")
                        }
                        onAnswer(args)
                    }
                }
            }
        }
        .onAppear { values = DataFormFieldsView.initialValues(form) }
    }

    private var images: [String: UIImage] {
        var out: [String: UIImage] = [:]
        for (cid, media) in challenge.media {
            if let base64 = media.data, let data = Data(base64Encoded: base64, options: .ignoreUnknownCharacters), let image = UIImage(data: data) {
                out[cid] = image
            }
        }
        return out
    }
}
