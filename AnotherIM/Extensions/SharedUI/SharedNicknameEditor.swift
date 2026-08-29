import SwiftUI

struct SharedNicknameEditor: View {
    let title: String
    @Binding var text: String
    let isEnabled: Bool
    let canSave: Bool
    let isWorking: Bool
    let action: () -> Void

    var body: some View {
        HStack(spacing: UIConstants.Spacing.default) {
            TextField(
                "",
                text: $text,
                prompt: Text(title)
                    .foregroundStyle(Color.Material.Text.placeholder)
            )
            .textFieldStyle(.plain)
            .font(.body2)
            .foregroundStyle(Color.Material.Text.main)
            .tint(Color.Material.Elements.active)
            .textInputAutocapitalization(.words)
            .submitLabel(.done)
            .disabled(!isEnabled || isWorking)
            .onSubmit(saveIfPossible)

            if isWorking {
                ProgressView()
                    .frame(
                        width: SharedListRowIconSize.extraSmall.size,
                        height: SharedListRowIconSize.extraSmall.size
                    )
            } else if canSave {
                Button(action: saveIfPossible) {
                    Image(systemName: "checkmark")
                        .font(.body2semibold)
                        .foregroundStyle(Color.Material.Elements.active)
                        .frame(
                            width: SharedListRowIconSize.extraSmall.size,
                            height: SharedListRowIconSize.extraSmall.size
                        )
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L10n.Global.save)
            }
        }
        .opacity(isEnabled ? 1 : 0.6)
    }
}

private extension SharedNicknameEditor {
    func saveIfPossible() {
        guard isEnabled, canSave, !isWorking else { return }
        action()
    }
}
