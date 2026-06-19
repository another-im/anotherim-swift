// import another_xmpp_swift
// import SwiftUI
//
// struct ConversationScreenInputBox: View {
//     @State private var _msgToSend = ""
//     @FocusState.Binding var isFocused: Bool
//
//     var body: some View {
//         HStack(alignment: .bottom, spacing: UIConstants.mediumSpacing) {
//             TextInputActionButton(
//                 iconName: "paperclip",
//                 foregroundStyle: Color.Material.Elements.active,
//                 action: showAttachmentPicker
//             )
//
//             TextField(
//                 "",
//                 text: $_msgToSend,
//                 prompt: Text(L10n.Chat.textfieldPrompt)
//                     .foregroundStyle(Color.Material.Shape.separator),
//                 axis: .vertical
//             )
//             .font(.body1)
//             .foregroundStyle(Color.Material.Text.main)
//             .accentColor(.Material.Shape.black)
//             .focused($isFocused)
//             .lineLimit(1 ... 10)
//             .padding(.horizontal, UIConstants.mediumPadding)
//             .padding(.vertical, UIConstants.smallPadding)
//             .materialBackground()
//
//             TextInputActionButton(
//                 iconName: msgToSend.isEmpty ? "paperplane" : "paperplane.fill",
//                 foregroundStyle: msgToSend.isEmpty ? Color.Material.Elements.inactive : .Material.Elements.active,
//                 action: sendMessage
//             )
//         }
//         .contentShape(Rectangle())
//         .onAppear(perform: autofocusIfNeeded)
//     }
//
//     var msgToSend: String {
//         _msgToSend.trimmingCharacters(in: .whitespacesAndNewlines)
//     }
// }
//
// // MARK: - InputBox actions
// private extension ConversationScreenInputBox {
//     func sendMessage() {
//         guard !msgToSend.isEmpty else { return }
//         let msg = msgToSend // local copy
//         _msgToSend = ""
//         Task {
//             await appStore.send(.conversation(.sendText(msg)))
//         }
//     }
//
//     func showAttachmentPicker() {
//         print("Not implemented yet!")
//     }
//
//     func autofocusIfNeeded() {
//         guard UserData.Preferences.Interface.chatAutofocusAllowed else { return }
//         withTransaction(Transaction(animation: nil)) {
//             isFocused = true
//         }
//     }
// }
//
// // MARK: - Buttons
// private struct TextInputActionButton: View {
//     let iconName: String
//     let foregroundStyle: Color
//     let action: () -> Void
//
//     var body: some View {
//         Button(action: action) {
//             Image(systemName: iconName)
//                 .font(.icon)
//                 .foregroundStyle(foregroundStyle)
//                 .symbolRenderingMode(.monochrome)
//                 .contentShape(Rectangle())
//         }
//         .padding(UIConstants.smallPadding)
//         .materialBackground()
//     }
// }
