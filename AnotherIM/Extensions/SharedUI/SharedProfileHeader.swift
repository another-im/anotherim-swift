import SwiftUI

struct SharedProfileHeader<Avatar: View, Actions: View>: View {
    let name: String
    let editValue: String
    let jid: String
    let isEditable: Bool
    let isWorking: Bool
    let onSave: (String) -> Void
    let onCopy: () -> Void
    let avatar: Avatar
    let actions: Actions

    @State private var draft = ""
    @State private var isEditing = false

    init(
        name: String,
        editValue: String,
        jid: String,
        isEditable: Bool,
        isWorking: Bool,
        onSave: @escaping (String) -> Void,
        onCopy: @escaping () -> Void,
        @ViewBuilder avatar: () -> Avatar,
        @ViewBuilder actions: () -> Actions
    ) {
        self.name = name
        self.editValue = editValue
        self.jid = jid
        self.isEditable = isEditable
        self.isWorking = isWorking
        self.onSave = onSave
        self.onCopy = onCopy
        self.avatar = avatar()
        self.actions = actions()
    }

    var body: some View {
        VStack(spacing: SharedStyle.Spacing.default) {
            avatar
            nameControl
            jidControl
            actions
        }
        .frame(maxWidth: .infinity)
    }
}

private extension SharedProfileHeader {
    @ViewBuilder
    var nameControl: some View {
        if isEditing {
            HStack(spacing: SharedStyle.Spacing.small) {
                TextField("", text: $draft)
                    .textFieldStyle(.plain)
                    .font(SharedStyle.Fonts.scaled(22, weight: .semibold, design: .rounded, relativeTo: .title2))
                    .foregroundStyle(SharedStyle.Colors.Text.main)
                    .multilineTextAlignment(.center)
                    .textInputAutocapitalization(.words)
                    .submitLabel(.done)
                    .onSubmit(saveIfPossible)

                if isWorking {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    Button {
                        isEditing = false
                    } label: {
                        Image(systemName: "xmark")
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(String(localized: .globalCancel))

                    if canSave {
                        Button(action: saveIfPossible) {
                            Image(systemName: "checkmark")
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(String(localized: .globalSave))
                    }
                }
            }
            .tint(SharedStyle.Colors.Elements.active)
        } else if isEditable {
            Button {
                draft = editValue
                isEditing = true
            } label: {
                nameLabel
            }
            .buttonStyle(.plain)
            .disabled(isWorking)
            .accessibilityLabel(String(localized: "Edit name"))
        } else {
            nameLabel
        }
    }

    var nameLabel: some View {
        HStack(spacing: SharedStyle.Spacing.small) {
            Text(name)
            if isEditable {
                Image(systemName: "pencil")
                    .font(SharedStyle.Fonts.body3)
                    .foregroundStyle(SharedStyle.Colors.Elements.active)
            }
        }
        .font(SharedStyle.Fonts.scaled(22, weight: .semibold, design: .rounded, relativeTo: .title2))
        .foregroundStyle(SharedStyle.Colors.Text.main)
    }

    var jidControl: some View {
        Button(action: onCopy) {
            HStack(spacing: SharedStyle.Spacing.small) {
                Text(jid)
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
                Image(systemName: "document.on.document")
                    .foregroundStyle(SharedStyle.Colors.Elements.active)
            }
            .font(SharedStyle.Fonts.body3)
        }
        .buttonStyle(.plain)
    }

    var canSave: Bool {
        normalized(draft) != normalized(editValue)
    }

    func saveIfPossible() {
        guard isEditable, canSave, !isWorking else { return }
        onSave(draft)
        isEditing = false
    }

    func normalized(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
