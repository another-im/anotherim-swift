import SwiftUI
import UIKit

struct ConversationTextInput: View {
    @Environment(\.router) var router

    @State private var messageStr = ""
    @FocusState private var isFocused: Bool
    @Binding var autoJump: Bool
    
    @Binding var showAttachmentsView: Bool

    var body: some View {
        VStack(spacing: 0) {
            Rectangle()
                .foregroundStyle(Color.Material.Shape.separator)
                .frame(height: 0.5)
                .padding(.bottom, 8)
            // if !state.replyText.isEmpty {
            //     VStack(spacing: 0) {
            //         HStack(alignment: .top) {
            //             Text(state.replyText)
            //                 .font(.body3)
            //                 .foregroundStyle(Color.Material.Text.main)
            //                 .multilineTextAlignment(.leading)
            //                 .lineLimit(3)
            //                 .padding(8)
            //             Spacer()
            //             Image(systemName: "xmark")
            //                 .font(.title2)
            //                 .foregroundStyle(Color.Material.Elements.active)
            //                 .padding(.leading, 8)
            //                 .tappablePadding(.symmetric(8)) {
            //                     Task {
            //                         await store.dispatch(action: .conversationAction(.setReplyText(nil)))
            //                     }
            //                 }
            //                 .padding(8)
            //         }
            //         .frame(maxWidth: .infinity)
            //         .background(RoundedRectangle(cornerRadius: 4)
            //             .foregroundStyle(Color.Material.Background.light)
            //             .shadow(radius: 0.5)
            //         )
            //         .padding(.bottom, 8)
            //         .padding(.horizontal, 8)
            //     }
            //     .padding(.horizontal, 8)
            // }
            HStack {
                Button(action: {
                    showAttachmentsView = true
                }, label: {
                    Image(systemName: "paperclip")
                        .font(.title2)
                        .foregroundStyle(Color.Material.Elements.active)
                        .padding(.leading, 8)
                })

                // .tappablePadding(.symmetric(8)) {
                //     router.showScreen(.fullScreenCover) { _ in
                //         AttachmentPickerScreen()
                //             .environmentObject(messages)
                //             .environmentObject(attachments)
                //     }
                // }
                TextField("", text: $messageStr, prompt: Text(L10n.Chat.textfieldPrompt).foregroundStyle(Color.Material.Shape.separator), axis: .vertical)
                    .font(.body1)
                    .foregroundStyle(Color.Material.Text.main)
                    .accentColor(.Material.Shape.black)
                    .focused($isFocused)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Color.Material.Background.light)
                    .clipShape(RoundedRectangle(cornerRadius: UIConstants.defaultCornerRadius))
                    .overlay(RoundedRectangle(cornerRadius: UIConstants.defaultCornerRadius).stroke(Color.Material.Shape.separator, lineWidth: 1))
                    .padding(.vertical, 4)
                let img = messageStr.isEmpty ? "paperplane" : "paperplane.fill"
                Image(systemName: img)
                    .font(.title2)
                    .foregroundStyle(messageStr.isEmpty ? Color.Material.Elements.inactive : .Material.Elements.active)
                    .padding(.trailing, 8)
                    .tappablePadding(.symmetric(8)) {
                        if !messageStr.isEmpty {
                            autoJump = true
                            Task { [messageStr] in
                                let str = composed(msg: messageStr)
                                await appStore.send(.conversation(.sendText(str)))
                            }
                            messageStr = ""
                        }
                    }
            }
        }
        .padding(.bottom, 8)
        .background(Color.Material.Background.dark)
        .onAppear {
            guard UserData.Preferences.Interface.chatAutofocusAllowed else { return }
            withTransaction(Transaction(animation: nil)) {
                isFocused = true
            }
        }
        // .onChange(of: state.replyText) { new in
        //     if !new.isEmpty {
        //         isFocused = true
        //     }
        // }
    }

    private func composed(msg: String) -> String {
        var result = ""
        // if !state.replyText.isEmpty {
        //     result += state.replyText.makeReply + "\n\n"
        // }
        result += msg
        return result
    }
}
