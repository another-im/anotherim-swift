import SwiftUI

struct SharedNicknameEditor: View {
    let title: String
    @Binding var text: String
    let isEnabled: Bool
    let canSave: Bool
    let isWorking: Bool
    let action: () -> Void

    var body: some View {
        HStack(spacing: SharedStyle.Spacing.default) {
            TextField(
                "",
                text: $text,
                prompt: Text(title)
                    .foregroundStyle(SharedStyle.Colors.Text.placeholder)
            )
            .textFieldStyle(.plain)
            .font(SharedStyle.Fonts.body2)
            .foregroundStyle(SharedStyle.Colors.Text.main)
            .tint(SharedStyle.Colors.Elements.active)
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
                        .font(SharedStyle.Fonts.body2semibold)
                        .foregroundStyle(SharedStyle.Colors.Elements.active)
                        .frame(
                            width: SharedListRowIconSize.extraSmall.size,
                            height: SharedListRowIconSize.extraSmall.size
                        )
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: .globalSave))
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
