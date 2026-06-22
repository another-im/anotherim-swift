import another_xmpp
import SwiftUI

struct ChatScreenInputBox: View {
    @State private var _msgToSend = ""
    @FocusState.Binding var isFocused: Bool
    let onSend: (String) -> Void

    var body: some View {
        HStack(alignment: .bottom, spacing: UIConstants.Spacing.medium) {
            TextInputActionButton(
                iconName: "paperclip",
                foregroundStyle: Color.Material.Elements.active,
                action: showAttachmentPicker
            )

            TextField(
                "",
                text: $_msgToSend,
                prompt: Text(L10n.Chat.textfieldPrompt)
                    .foregroundStyle(Color.Material.Shape.separator),
                axis: .vertical
            )
            .font(.body1)
            .foregroundStyle(Color.Material.Text.main)
            .accentColor(.Material.Shape.black)
            .focused($isFocused)
            .lineLimit(1 ... 10)
            .padding(.horizontal, UIConstants.Padding.medium)
            .padding(.vertical, UIConstants.Padding.small)
            .materialBackground()

            TextInputActionButton(
                iconName: msgToSend.isEmpty ? "paperplane" : "paperplane.fill",
                foregroundStyle: msgToSend.isEmpty ? Color.Material.Elements.inactive : .Material.Elements.active,
                action: sendMessage
            )
        }
        .contentShape(Rectangle())
        .onAppear(perform: autofocusIfNeeded)
    }

    var msgToSend: String {
        _msgToSend.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

// MARK: - InputBox actions
private extension ChatScreenInputBox {
    func sendMessage() {
        guard !msgToSend.isEmpty else { return }
        let message = msgToSend
        _msgToSend = ""
        onSend(message)
    }

    func showAttachmentPicker() {
        print("Not implemented yet!")
    }

    func autofocusIfNeeded() {
        // guard UserData.Preferences.Interface.chatAutofocusAllowed else { return }
        // withTransaction(Transaction(animation: nil)) {
        //     isFocused = true
        // }
    }
}

// MARK: - Buttons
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
