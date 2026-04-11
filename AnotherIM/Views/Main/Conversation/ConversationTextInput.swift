import another_xmpp_swift
import SwiftUI

struct ConversationTextInput: View {
    @Environment(\.router) private var router
    @Binding var loadingState: ConversationState.LoadingState

    let isChatSecure: Bool
    let maxAttachmentSizeBytes: Int?
    let replyToMessage: Message?
    let onSendRequested: () -> Void
    let onSendText: (String) -> Void
    let onClearReplyTarget: () -> Void
    var onHeightChange: ((CGFloat) -> Void)?

    @State private var message = ""
    @State private var showSendingOverlay = false
    @State private var sendingOverlayTask: Task<Void, Never>?
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(alignment: .bottom, spacing: UIConstants.mediumSpacing) {
            TextInputActionButton(
                iconName: "paperclip",
                foregroundStyle: Color.Material.Elements.active,
                action: showAttachmentPicker
            )

            VStack(alignment: .leading, spacing: UIConstants.mediumSpacing) {
                TextInputReplyView(
                    replyToMessage: replyToMessage,
                    onClearReplyTarget: onClearReplyTarget
                )
                textField
            }
            .padding(.horizontal, UIConstants.mediumPadding)
            .padding(.vertical, UIConstants.smallPadding)
            .materialBackground()

            TextInputActionButton(
                iconName: canSend ? "paperplane.fill" : "paperplane",
                foregroundStyle: canSend ? .Material.Elements.active : Color.Material.Elements.inactive,
                action: sendMessage
            )
        }
        .contentShape(Rectangle())
        .measureHeight { onHeightChange?($0) }
        .overlay(alignment: .top) {
            SendingOverlayView(isVisible: showSendingOverlay)
                .offset(y: -UIConstants.chatInputBottomPadding)
        }
        .onAppear(perform: autofocusIfNeeded)
        .onDisappear(perform: cancelSendingOverlayTask)
        .onChange(of: loadingState) { _, newState in
            updateSendingOverlay(for: newState)
        }
    }
}

private extension ConversationTextInput {
    var trimmedMessage: String {
        message.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var canSend: Bool {
        !trimmedMessage.isEmpty
    }

    var textField: some View {
        TextField(
            "",
            text: $message,
            prompt: Text(L10n.Chat.textfieldPrompt)
                .foregroundStyle(Color.Material.Shape.separator),
            axis: .vertical
        )
        .font(.body1)
        .foregroundStyle(Color.Material.Text.main)
        .accentColor(.Material.Shape.black)
        .focused($isFocused)
        .lineLimit(1 ... 10)
    }

    func showAttachmentPicker() {
        router.showResizableSheet(
            sheetDetents: [.fraction(2.0 / 3.0)],
            selection: nil,
            showDragIndicator: false
        ) { _ in
            AttachmentPickerSheet(
                isChatSecure: isChatSecure,
                maxAttachmentSizeBytes: maxAttachmentSizeBytes
            )
        }
    }

    func sendMessage() {
        let text = trimmedMessage
        guard !text.isEmpty else { return }
        onSendText(text)
        onSendRequested()
        message.removeAll()
    }

    func autofocusIfNeeded() {
        guard UserData.Preferences.Interface.chatAutofocusAllowed else { return }
        withTransaction(Transaction(animation: nil)) {
            isFocused = true
        }
    }

    func updateSendingOverlay(for state: ConversationState.LoadingState) {
        cancelSendingOverlayTask()

        guard state == .sending else {
            withAnimation(.easeInOut(duration: 0.2)) {
                showSendingOverlay = false
            }
            return
        }

        showSendingOverlay = false
        sendingOverlayTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard !Task.isCancelled, loadingState == .sending else { return }
            withAnimation(.easeInOut(duration: 0.2)) {
                showSendingOverlay = true
            }
        }
    }

    func cancelSendingOverlayTask() {
        sendingOverlayTask?.cancel()
        sendingOverlayTask = nil
    }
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
        .padding(UIConstants.smallPadding)
        .materialBackground()
    }
}

private struct SendingOverlayView: View {
    let isVisible: Bool

    var body: some View {
        if isVisible {
            HStack(spacing: UIConstants.defaultSpacing) {
                ProgressView()
                    .controlSize(.small)
                Text(L10n.Chat.Message.Status.sending)
                    .font(.body2semibold)
                    .foregroundStyle(Color.Material.Text.main)
            }
            .padding(.vertical, UIConstants.mediumPadding)
            .padding(.horizontal, UIConstants.defaultPadding)
            .materialBackground(cornerRadius: UIConstants.bigCornerRadius)
            .transition(
                .asymmetric(
                    insertion: .move(edge: .bottom).combined(with: .opacity),
                    removal: .opacity
                )
            )
        }
    }
}

private struct TextInputReplyView: View {
    let replyToMessage: Message?
    let onClearReplyTarget: () -> Void

    var body: some View {
        if let replyToMessage {
            HStack(alignment: .top, spacing: UIConstants.mediumSpacing) {
                VStack(alignment: .leading, spacing: UIConstants.mediumSpacing) {
                    Text(L10n.Chat.Reply.title(replyToMessage.senderId))
                        .font(.title2semibold)
                        .foregroundStyle(Color.Material.Shape.black)
                        .lineLimit(1)

                    replyText(for: replyToMessage)
                        .font(.body2)
                        .lineLimit(1)
                }

                Button(action: onClearReplyTarget) {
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

    @ViewBuilder
    private func replyText(for message: Message) -> some View {
        if message.isAttachment {
            Text(L10n.Chat.Reply.attachment)
                .foregroundStyle(Color.Material.Chat.systemText)
        } else {
            Text(message.body ?? "")
                .foregroundStyle(Color.Material.Text.main)
        }
    }
}
