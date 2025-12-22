import SwiftUI

struct ConversationTextInput: View {
    @Environment(\.router) var router

    let isChatSecure: Bool

    @Binding var needScrollToBottom: (() -> Void)?
    var maxAttachmentSizeBytes: Int?
    var onHeightChange: ((CGFloat) -> Void)?

    @State private var messageStr: String = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            // Reply section

            VStack(spacing: UIConstants.defaultSpacing) {
                // Text field
                TextField(
                    "",
                    text: $messageStr,
                    prompt: Text(L10n.Chat.textfieldPrompt)
                        .foregroundStyle(Color.Material.Shape.separator),
                    axis: .vertical
                )
                .font(.body1)
                .foregroundStyle(Color.Material.Text.main)
                .accentColor(.Material.Shape.black)
                .focused($isFocused)
                .lineLimit(1...10)

                // Actions
                HStack(alignment: .center, spacing: UIConstants.mediumSpacing) {
                    Image(systemName: "paperclip")
                        .font(.title2)
                        .foregroundStyle(Color.Material.Elements.active)
                        .frame(width: 24, height: 24)
                        .tappablePadding(.symmetric(8)) {
                            router.showResizableSheet(
                                sheetDetents: [.fraction(2/3)],
                                selection: nil,
                                showDragIndicator: false
                            ) { _ in
                                AttachmentPickerSheet(
                                    isChatSecure: isChatSecure,
                                    maxAttachmentSizeBytes: maxAttachmentSizeBytes
                                )
                            }
                        }

                    Spacer()

                    Image(systemName: messageStr.isEmpty ? "paperplane" : "paperplane.fill")
                        .font(.title2)
                        .foregroundStyle(messageStr.isEmpty ? Color.Material.Elements.inactive : .Material.Elements.active)
                        .frame(width: 24, height: 24)
                        .tappablePadding(.symmetric(8)) {
                            guard !messageStr.isEmpty else { return }
                            Task { [messageStr] in
                                await appStore.send(.conversation(.sendText(composed(msg: messageStr))))
                            }
                            messageStr.removeAll()
                        }
                }
            }
            .padding([.top, .horizontal], UIConstants.mediumPadding)
            .padding(.bottom, UIConstants.smallPadding)
        }
        .contentShape(Rectangle())
        .measureHeight { height in
            onHeightChange?(height)
        }
        .overlay(alignment: .topTrailing) {
            ConversationFloatingButtonView(
                needScrollToBottom: $needScrollToBottom
            )
            .offset(x: 0, y: -UIConstants.tabBarHeight)
        }
        .materialBackground()
        .padding(.horizontal, UIConstants.smallPadding)
        .padding(.bottom, UIConstants.smallPadding)
        .onAppear {
            guard UserData.Preferences.Interface.chatAutofocusAllowed else { return }
            withTransaction(Transaction(animation: nil)) {
                isFocused = true
            }
        }
    }

    private func composed(msg: String) -> String {
        var result = ""
        result += msg
        return result
    }
}
