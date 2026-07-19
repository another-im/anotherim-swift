import SwiftUI

struct ChatScreenInputBox: View {
    @FocusState.Binding var isFocused: Bool
    let isEnabled: Bool
    let onChanged: @MainActor (String) -> Void
    let onSend: @MainActor (String) async -> Bool

    @State private var text = ""
    @State private var isSending = false

    var body: some View {
        HStack(alignment: .bottom, spacing: UIConstants.Spacing.medium) {
            #if false
                // TODO: Restore after attachment integration.
                TextInputActionButton(
                    iconName: "plus",
                    foregroundStyle: Color.Material.Elements.active,
                    action: showAttachmentPicker
                )
            #endif

            TextField(
                "",
                text: $text,
                prompt: Text(L10n.Chat.textfieldPrompt)
                    .foregroundStyle(Color.Material.Shape.separator),
                axis: .vertical
            )
                .textFieldStyle(.plain)
                .font(.body1)
                .foregroundStyle(Color.Material.Text.main)
                .tint(Color.Material.Shape.black)
                .focused($isFocused)
                .lineLimit(1 ... 10)
                .padding(.horizontal, UIConstants.Padding.medium)
                .padding(.vertical, UIConstants.Padding.small)
                .materialBackground()
                .onChange(of: text) { _, value in
                    onChanged(value)
                }

            TextInputActionButton(
                iconName: trimmedText.isEmpty ? "paperplane" : "paperplane.fill",
                foregroundStyle: canSend ? Color.Material.Elements.active : Color.Material.Elements.inactive,
                action: sendMessage
            )
            .disabled(!canSend)
        }
        .contentShape(Rectangle())
        .disabled(!isEnabled)
        .opacity(isEnabled ? 1 : 0.45)
        .onChange(of: isEnabled) { _, isEnabled in
            guard !isEnabled else { return }
            isFocused = false
        }
    }

    private var trimmedText: String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var canSend: Bool {
        isEnabled && !isSending && !trimmedText.isEmpty
    }

    private func sendMessage() {
        guard canSend else { return }
        let message = trimmedText
        isSending = true
        Task { @MainActor in
            let sent = await onSend(message)
            if sent {
                text = ""
            }
            isSending = false
        }
    }

    private func showAttachmentPicker() {}
}

private struct TextInputActionButton: View {
    let iconName: String
    let foregroundStyle: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: iconName)
                .font(.icon)
                .foregroundStyle(foregroundStyle)
                .symbolRenderingMode(.monochrome)
                .contentShape(Rectangle())
        }
        .padding(UIConstants.Padding.small)
        .materialBackground()
    }
}
