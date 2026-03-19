import SwiftUI
import another_xmpp_swift

struct ConversationTextInput: View {
    @Environment(\.router) var router

    @Binding var loadingState: ConversationState.LoadingState
    @Binding var needScrollToBottom: (() -> Void)?

    let isChatSecure: Bool

    var maxAttachmentSizeBytes: Int?
    var onHeightChange: ((CGFloat) -> Void)?

    @State private var messageStr: String = ""

    @State private var replyToMessage: Message?

    @State private var showSendingOverlay = false
    @State private var sendingOverlayTask: Task<Void, Never>?

    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(alignment: .bottom, spacing: UIConstants.mediumSpacing) {
            // Attachments
            TextInputActionButton(
                iconName: "paperclip",
                foregroundStyle: Color.Material.Elements.active
            ) {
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

            // Text field
            VStack(alignment: .leading, spacing: UIConstants.mediumSpacing) {
                TextInputReplyView(
                    replyToMessage: $replyToMessage
                )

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
            }
            .padding(.horizontal, UIConstants.mediumPadding)
            .padding(.vertical, UIConstants.smallPadding)
            .materialBackground()

            // Send
            TextInputActionButton(
                iconName: messageStr.isEmpty ? "paperplane" : "paperplane.fill",
                foregroundStyle: messageStr.isEmpty ? Color.Material.Elements.inactive : .Material.Elements.active
            ) {
                guard !messageStr.isEmpty else { return }
                Task { [messageStr] in
                    await appStore.send(.conversation(.sendText(composed(msg: messageStr))))
                }
                messageStr.removeAll()
            }
        }
        .contentShape(Rectangle())
        .measureHeight { height in
            onHeightChange?(height)
        }
        .overlay(alignment: .topTrailing) {
            if ![.empty, .loadingInitial].contains(loadingState) {
                ConversationFloatingButtonView(
                    needScrollToBottom: $needScrollToBottom
                )
                .offset(x: 0, y: -UIConstants.chatInputBottomPadding)
            }
        }
        .overlay(alignment: .top) {
            sendingStateOverlay()
                .offset(x: 0, y: -UIConstants.chatInputBottomPadding)
        }
        .padding(.horizontal, UIConstants.smallPadding)
        .padding(.bottom, UIConstants.smallPadding)
        .task {
            for await state in await appStore.stateStream() {
                replyToMessage = state.conversation.replyToMessage
            }
        }
        .onAppear {
            guard UserData.Preferences.Interface.chatAutofocusAllowed else { return }
            withTransaction(Transaction(animation: nil)) {
                isFocused = true
            }
        }
        .onChange(of: loadingState) { _, newState in
            setSendingOverlayTask(with: newState)
        }
    }

    private func composed(msg: String) -> String {
        var result = ""
        result += msg
        return result
    }

    @ViewBuilder
    private func sendingStateOverlay() -> some View {
        if showSendingOverlay {
            HStack(spacing: UIConstants.defaultSpacing) {
                ProgressView()
                    .controlSize(.small)

                Text(L10n.Chat.Message.Status.sending)
                    .font(.body2semibold)
                    .foregroundStyle(Color.Material.Text.main)
            }
            .padding(.vertical, UIConstants.mediumPadding)
            .padding(.horizontal, UIConstants.defaultPadding)
            .materialBackground(
                cornerRadius: UIConstants.bigCornerRadius
            )
            .transition(.asymmetric(
                insertion: .move(edge: .bottom).combined(with: .opacity),
                removal: .opacity
            ))
        }
    }

    private func setSendingOverlayTask(with state: ConversationState.LoadingState) {
        sendingOverlayTask?.cancel()

        if state == .sending {
            showSendingOverlay = false

            sendingOverlayTask = Task { @MainActor in
                try? await Task.sleep(nanoseconds: 300_000_000)
                guard !Task.isCancelled, loadingState == .sending else { return }
                withAnimation(.easeInOut(duration: 0.2)) {
                    showSendingOverlay = true
                }
            }
        } else {
            withAnimation(.easeInOut(duration: 0.2)) {
                showSendingOverlay = false
            }
        }
    }
}

private struct TextInputActionButton: View {
    let iconName: String
    let foregroundStyle: Color
    let action: () -> Void

    var body: some View {
        Button {
            action()
        } label: {
            Image(systemName: iconName)
                .font(.icon)
                .foregroundStyle(foregroundStyle)
                .symbolRenderingMode(.monochrome)
                .contentShape(Rectangle())
        }
        .padding(UIConstants.smallPadding)
        .materialBackground()
    }
}

private struct TextInputReplyView: View {
    @Binding var replyToMessage: Message?

    var body: some View {
        if let replyToMessage {
            HStack(alignment: .top, spacing: UIConstants.mediumSpacing) {
                VStack(alignment: .leading, spacing: UIConstants.mediumSpacing) {
                    Text(L10n.Chat.Reply.title(replyToMessage.from))
                        .font(.title2semibold)
                        .foregroundStyle(Color.Material.Shape.black)
                        .lineLimit(1)

                    Group {
                        if replyToMessage.isAttachment {
                            Text(L10n.Chat.Reply.attachment)
                                .foregroundStyle(Color.Material.Chat.systemText)
                        } else {
                            Text(replyToMessage.body ?? "")
                                .foregroundStyle(Color.Material.Text.main)
                        }
                    }
                    .font(.body2)
                    .lineLimit(1)
                }

                Button {
                    Task {
                        await appStore.send(.conversation(.clearReplyTarget))
                    }
                } label: {
                    Image(systemName: "xmark")
                        .font(.body2)
                        .foregroundStyle(Color.Material.Elements.active)
                        .contentShape(Rectangle())
                }
            }
            .padding(UIConstants.smallPadding)
            .frame(maxWidth: .infinity)
            .background {
                RoundedRectangle(cornerRadius: UIConstants.defaultCornerRadius)
                    .fill(.ultraThinMaterial)
                    .overlay(alignment: .leading) {
                        Rectangle()
                            .frame(width: 4)
                            .foregroundStyle(Color.Material.Shape.black)
                    }
            }
            .clipShape(RoundedRectangle(cornerRadius: UIConstants.defaultCornerRadius))
        }
    }
}
