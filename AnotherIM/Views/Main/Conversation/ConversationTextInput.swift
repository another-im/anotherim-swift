import SwiftUI
import UIKit

struct ConversationTextInput: View {
    @Environment(\.router) var router

    let isChatSecure: Bool

    @State private var messageStr: String = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            Divider()
            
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
            HStack(alignment: .bottom) {
                Button {
                    router.showResizableSheet(
                        sheetDetents: [.fraction(2/3)],
                        selection: nil,
                        showDragIndicator: false
                    ) { _ in
                        AttachmentPickerSheet(
                            isChatSecure: isChatSecure
                        )
                    }
                } label: {
                    Image(systemName: "paperclip")
                        .font(.title2)
                        .foregroundStyle(Color.Material.Elements.active)
                        .frame(width: 24, height: 24)
                        .padding(.bottom, 6)
                }

                TextField("", text: $messageStr, prompt: Text(L10n.Chat.textfieldPrompt).foregroundStyle(Color.Material.Shape.separator), axis: .vertical)
                    .font(.body1)
                    .foregroundStyle(Color.Material.Text.main)
                    .accentColor(.Material.Shape.black)
                    .focused($isFocused)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Color.Material.Background.light)
                    .clipShape(RoundedRectangle(cornerRadius: UIConstants.defaultCornerRadius))
                    .overlay(RoundedRectangle(cornerRadius: UIConstants.defaultCornerRadius).stroke(Color.Material.Background.dark, lineWidth: 1))

                Image(systemName: messageStr.isEmpty ? "paperplane" : "paperplane.fill")
                    .font(.title2)
                    .foregroundStyle(messageStr.isEmpty ? Color.Material.Elements.inactive : .Material.Elements.active)
                    .frame(width: 24, height: 24)
                    .padding(.bottom, 6)
                    .tappablePadding(.symmetric(8)) {
                        guard !messageStr.isEmpty else { return }
                        Task { [messageStr] in
                            await appStore.send(.conversation(.sendText(composed(msg: messageStr))))
                        }
                        messageStr.removeAll()
                    }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 12)
        }
        .background(.ultraThinMaterial)
        .frame(maxHeight: 300, alignment: .bottom)
        .ignoresSafeArea(.keyboard)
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
