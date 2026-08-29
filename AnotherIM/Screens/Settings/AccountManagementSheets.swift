import SwiftUI
import UIKit

struct AccountPasswordSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var password = ""
    @State private var confirmation = ""

    let submit: (String) -> Void

    var body: some View {
        Form {
            Section {
                SecureField(L10n.Settings.Account.Password.new, text: $password)
                    .textContentType(.newPassword)
                SecureField(L10n.Settings.Account.Password.confirm, text: $confirmation)
                    .textContentType(.newPassword)
            } footer: {
                if !confirmation.isEmpty, password != confirmation {
                    Text(L10n.Settings.Account.Password.mismatch)
                        .foregroundStyle(.red)
                }
            }

            Section {
                Button(L10n.Settings.Account.Password.action) {
                    submit(password)
                }
                .disabled(password.isEmpty || password != confirmation)

                Button(L10n.Global.cancel, role: .cancel) {
                    dismiss()
                }
            }
        }
    }
}

struct AccountRegistrationChallengeSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var values: [String: [String]]

    let challenge: RegistrationChallenge
    let submit: ([String: [String]]) -> Void
    let cancel: () -> Void

    init(
        challenge: RegistrationChallenge,
        initialValues: [String: [String]],
        submit: @escaping ([String: [String]]) -> Void,
        cancel: @escaping () -> Void
    ) {
        self.challenge = challenge
        self.submit = submit
        self.cancel = cancel
        _values = State(initialValue: initialValues)
    }

    var body: some View {
        Form {
            if let title = challenge.title, !title.isEmpty {
                Section {
                    Text(title)
                        .font(.headline)
                }
            }

            if let instructions = challenge.instructions, !instructions.isEmpty {
                Section {
                    Text(instructions)
                }
            }

            ForEach(Array(visibleFields.enumerated()), id: \.offset) { _, field in
                Section {
                    fieldView(field)
                    mediaView(field)
                } header: {
                    if let label = field.label, !label.isEmpty {
                        Text(label)
                    } else if !field.variable.isEmpty {
                        Text(field.variable)
                    }
                } footer: {
                    if let description = field.description, !description.isEmpty {
                        Text(description)
                    }
                }
            }

            Section {
                Button(L10n.Settings.Account.Registration.submit) {
                    didFinish = true
                    let result = values
                    dismiss()
                    submit(result)
                }
                .disabled(!isValid)

                Button(L10n.Global.cancel, role: .cancel) {
                    didFinish = true
                    dismiss()
                    cancel()
                }
            }
        }
        .onDisappear {
            if !didFinish {
                cancel()
            }
        }
    }

    @State private var didFinish = false
}

private extension AccountRegistrationChallengeSheet {
    var visibleFields: [RegistrationField] {
        challenge.fields.filter { !$0.hidden }
    }

    var editableFields: [RegistrationField] {
        visibleFields.filter { !$0.fixed }
    }

    var isValid: Bool {
        editableFields.allSatisfy { field in
            guard field.required else { return true }
            return !(values[field.variable] ?? []).allSatisfy { $0.isEmpty }
        }
    }

    @ViewBuilder
    func fieldView(_ field: RegistrationField) -> some View {
        switch field.type {
        case "fixed":
            Text(field.values.joined(separator: "\n"))
                .foregroundStyle(Color.Material.Text.sub)

        case "boolean":
            Toggle(
                field.label ?? field.variable,
                isOn: booleanBinding(field.variable)
            )

        case "list-single" where !field.options.isEmpty:
            Picker(field.label ?? field.variable, selection: singleValueBinding(field.variable)) {
                ForEach(field.options, id: \.value) { option in
                    Text(option.label ?? option.value)
                        .tag(option.value)
                }
            }

        case "list-multi" where !field.options.isEmpty:
            ForEach(field.options, id: \.value) { option in
                Toggle(
                    option.label ?? option.value,
                    isOn: listValueBinding(option.value, variable: field.variable)
                )
            }

        case "text-private":
            SecureField(field.label ?? field.variable, text: singleValueBinding(field.variable))
                .textContentType(.password)

        case "text-multi", "jid-multi":
            TextEditor(text: multiValueBinding(field.variable))
                .frame(minHeight: 96)

        default:
            TextField(field.label ?? field.variable, text: singleValueBinding(field.variable))
                .textContentType(field.type == "jid-single" ? .username : nil)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
        }
    }

    @ViewBuilder
    func mediaView(_ field: RegistrationField) -> some View {
        ForEach(Array(field.media.enumerated()), id: \.offset) { _, media in
            if let data = media.data, let image = UIImage(data: data) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
            } else if let url = URL(string: media.uri), media.mimeType.hasPrefix("image/") {
                AsyncImage(url: url) { image in
                    image
                        .resizable()
                        .scaledToFit()
                } placeholder: {
                    ProgressView()
                }
            }
        }
    }

    func singleValueBinding(_ variable: String) -> Binding<String> {
        Binding(
            get: { values[variable]?.first ?? "" },
            set: { values[variable] = [$0] }
        )
    }

    func multiValueBinding(_ variable: String) -> Binding<String> {
        Binding(
            get: { (values[variable] ?? []).joined(separator: "\n") },
            set: {
                values[variable] = $0
                    .split(separator: "\n", omittingEmptySubsequences: false)
                    .map(String.init)
            }
        )
    }

    func booleanBinding(_ variable: String) -> Binding<Bool> {
        Binding(
            get: {
                guard let value = values[variable]?.first?.lowercased() else { return false }
                return value == "1" || value == "true"
            },
            set: { values[variable] = [$0 ? "1" : "0"] }
        )
    }

    func listValueBinding(_ value: String, variable: String) -> Binding<Bool> {
        Binding(
            get: { values[variable, default: []].contains(value) },
            set: { selected in
                var current = values[variable, default: []]
                if selected {
                    if !current.contains(value) {
                        current.append(value)
                    }
                } else {
                    current.removeAll { $0 == value }
                }
                values[variable] = current
            }
        )
    }
}
