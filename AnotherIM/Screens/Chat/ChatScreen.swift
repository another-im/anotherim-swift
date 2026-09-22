import SwiftfulRouting
import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct ChatScreen: View {
    @Environment(\.router) private var router
    @EnvironmentObject private var env: AppEnvironment
    @StateObject private var viewModel: ChatViewModel
    @FocusState private var isInputFocused: Bool

    @State private var inputHeight: CGFloat = 0
    @State private var securityStatusHeight: CGFloat = 0
    @State private var scrollCommand: ScrollEngineScrollCommand<ChatScreenItem.ID> = .none
    @State private var scrollCommandToken: UInt64 = 0
    @State private var showsJumpButton = false
    @State private var previewPayload: ChatAttachmentPayload?
    @State private var sharePayload: ChatAttachmentPayload?
    @State private var editingMessage: MessageSnapshot?
    @State private var replyingToMessage: MessageSnapshot?
    @State private var reactionPickerMessage: MessageSnapshot?

    init(viewModel: ChatViewModel) {
        _viewModel = StateObject(wrappedValue: viewModel)
    }

    var body: some View {
        ScrollEngineListView(
            items: viewModel.items,
            cellContent: cellContent,
            contentVersions: viewModel.messageContentVersions,
            isLoadingOlder: viewModel.isLoadingOlder,
            contentInsets: .init(
                top: SharedStyle.TopBar.height + securityStatusHeight,
                left: 0,
                bottom: inputHeight,
                right: 0
            ),
            scrollCommand: scrollCommand,
            scrollCommandToken: scrollCommandToken,
            onReachedTop: viewModel.loadOlder,
            onIsAtBottomChanged: updateJumpButton,
            onVisibleItemsChanged: { topID, bottomID in
                viewModel.markVisibleMessagesRead(from: topID, through: bottomID)
            }
        )
        .ignoresSafeArea(.container, edges: [.top, .bottom])
        .safeAreaInset(edge: .bottom, spacing: 0) {
            inputBox
        }
        .gradientBackground()
        .overlay {
            if showsJumpButton {
                jumpButton
            }
        }
        .sharedTopBar(
            title: viewModel.title,
            subtitle: viewModel.subtitle,
            titleAction: showConversationInfo,
            background: .material(.ultraThinMaterial),
            leading: {
                SharedTopBarButton(
                    image: Image(systemName: "chevron.left"),
                    action: {
                        router.dismissScreen()
                    }
                )
            },
            trailing: {
                SharedAvatarView(
                    iconType: env.avatars.iconType(
                        for: viewModel.chat.peerJID,
                        account: viewModel.owner
                    ),
                    iconSize: .medium,
                    letterSource: viewModel.chat.peerJID == viewModel.owner ? nil : viewModel.title
                )
                .onTapGesture {
                    showConversationInfo()
                }
            },
            expandable: { _ in
                securityStatusSurface
            }
        )
        .overlay {
            if viewModel.isInitialLoading && viewModel.items.isEmpty {
                ProgressView()
            }
        }
        .animation(
            .spring(response: 0.32, dampingFraction: 0.9),
            value: viewModel.showsOMEMOStatusSurface
        )
        .onChange(of: viewModel.showsOMEMOStatusSurface) { _, isVisible in
            guard !isVisible else { return }
            securityStatusHeight = 0
        }
        .onChange(of: viewModel.replyJumpRequest) { _, request in
            guard let request else { return }
            scrollCommand = .scrollToItem(
                id: request.localID,
                position: .center,
                animated: true
            )
            scrollCommandToken &+= 1
        }
        .onChange(of: viewModel.lastError) { _, error in
            guard let error else { return }
            router.showStatusToast(.warning(title: error))
            viewModel.clearLastError()
        }
        .fullScreenCover(item: $previewPayload) { payload in
            ChatAttachmentPreview(payload: payload)
        }
        .sheet(item: $sharePayload) { payload in
            ChatAttachmentActivityView(item: payload.itemProvider)
        }
        .sheet(item: $reactionPickerMessage) { message in
            ChatReactionPicker(
                selectedReactions: Set(
                    message.reactions
                        .filter { reaction in reaction.reactedByMe }
                        .map(\.reaction)
                ),
                onSelect: { reaction in
                    viewModel.addReaction(reaction, on: message)
                }
            )
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
        }
        .task {
            await env.avatars.request(viewModel.chat.peerJID, account: viewModel.owner)
            await viewModel.start()
        }
        .onDisappear {
            viewModel.stop()
        }
    }
}

private extension ChatScreen {
    @ViewBuilder
    func cellContent(_ item: ChatScreenItem) -> some View {
        switch item {
        case .message(let container):
            ChatScreenViewMessage(
                avatars: env.avatars,
                owner: viewModel.owner,
                container: container,
                canRetry: viewModel.canRetry(container.message),
                canReply: viewModel.canReply(container.message),
                canReact: viewModel.canReact(container.message),
                canEdit: viewModel.canEdit(container.message),
                canRetract: viewModel.canRetract(container.message),
                allowsPlaintextFallback: viewModel.allowsPlaintextFallback(container.message),
                replyTarget: viewModel.replyTarget(for: container.message),
                replyPeerName: viewModel.title,
                attachmentStates: viewModel.attachmentStates,
                busyAttachmentIDs: viewModel.busyAttachmentIDs,
                pendingRemovedReactions: viewModel.pendingReactionRemovals[container.message.localID] ?? [],
                onRetry: {
                    viewModel.retry(container.message)
                },
                onReply: {
                    editingMessage = nil
                    replyingToMessage = container.message
                    isInputFocused = true
                },
                onOpenReply: {
                    viewModel.jumpToReplyTarget(container.message)
                },
                onAddReaction: { reaction in
                    viewModel.addReaction(reaction, on: container.message)
                },
                onRemoveReaction: { reaction in
                    viewModel.removeReaction(reaction, on: container.message)
                },
                onMoreReactions: {
                    Task { @MainActor in
                        await Task.yield()
                        reactionPickerMessage = container.message
                    }
                },
                onEdit: {
                    replyingToMessage = nil
                    editingMessage = container.message
                },
                onRetract: {
                    viewModel.retract(container.message)
                },
                onPlaintextFallback: {
                    viewModel.fallbackToPlaintext(container.message)
                },
                onOpenAttachment: { attachment in
                    Task {
                        guard let content = await viewModel.attachmentContent(attachment) else { return }
                        previewPayload = ChatAttachmentPayload(content: content)
                    }
                },
                onShareAttachment: { attachment in
                    Task {
                        guard let content = await viewModel.attachmentContent(attachment) else { return }
                        sharePayload = ChatAttachmentPayload(content: content)
                    }
                }
            )

        case .pendingAttachment(let item):
            ChatScreenPendingAttachmentView(
                send: item.send,
                canRetry: viewModel.canSend,
                onRetry: {
                    viewModel.retryAttachmentSend(item.send)
                }
            )

        case .daySeparator(let separator):
            ChatScreenRowViewDateSeparator(separator: separator)
        }
    }

    var inputBox: some View {
        ChatScreenInputBox(
            isFocused: $isInputFocused,
            isEnabled: viewModel.canSend,
            canAttach: viewModel.canAttach,
            allowsFileAttachments: env.attachmentSettings.accessFromFiles,
            autofocusAllowed: env.interfaceSettings.chatAutofocus,
            attachmentLimit: viewModel.attachmentLimit,
            attachments: viewModel.pendingAttachments,
            isPreparingAttachments: viewModel.isPreparingAttachments,
            editingMessage: editingMessage,
            replyingToMessage: replyingToMessage,
            replyPeerName: viewModel.title,
            replyAttachmentStates: viewModel.attachmentStates,
            onChanged: { text in
                guard editingMessage == nil else { return }
                viewModel.inputChanged(text)
            },
            onCancelEditing: {
                editingMessage = nil
            },
            onCancelReplying: {
                replyingToMessage = nil
            },
            onAddAttachments: viewModel.addSelectedAttachments,
            onRemoveAttachment: viewModel.removePendingAttachment,
            onPickerError: viewModel.reportAttachmentPickerError,
            onEdit: viewModel.edit,
            onReply: viewModel.reply,
            onSend: viewModel.sendMessage
        )
        .padding(.horizontal, SharedStyle.Padding.default)
        .padding(.vertical, SharedStyle.Padding.small)
        .onGeometryChange(for: CGFloat.self) { geometry in
            geometry.size.height
        } action: { newHeight in
            inputHeight = newHeight
        }
    }

    @ViewBuilder
    var securityStatusSurface: some View {
        if viewModel.showsOMEMOStatusSurface {
            ChatScreenSecurityStatusView(
                snapshot: viewModel.omemoDialog,
                action: showEncryptionDetails
            )
            .transition(.move(edge: .top).combined(with: .opacity))
            .onGeometryChange(for: CGFloat.self) { geometry in
                geometry.size.height
            } action: { newHeight in
                securityStatusHeight = newHeight
            }
        }
    }

    var jumpButton: some View {
        VStack {
            Spacer()
            HStack {
                Spacer()
                Button {
                    scrollCommand = .scrollToBottom(animated: true)
                    scrollCommandToken &+= 1
                } label: {
                    Image(systemName: "arrow.down")
                        .foregroundStyle(SharedStyle.Colors.Elements.active)
                        .frame(width: 44, height: 44)
                        .materialBackground(cornerRadius: SharedStyle.CornerRadius.big)
                }
                .padding(.trailing, SharedStyle.Padding.medium)
                .padding(.bottom, inputHeight + SharedStyle.Padding.small)
            }
        }
    }

    func showConversationInfo() {
        isInputFocused = false

        if viewModel.chat.peerJID == viewModel.owner {
            Task { @MainActor in
                guard
                    let store = env.store,
                    let accounts = try? await store.accounts(),
                    let account = accounts.first(where: { $0.bareJID == viewModel.owner })
                else {
                    return
                }

                router.showScreen(.push) { _ in
                    AccountSettingsScreen(
                        viewModel: AccountSettingsViewModel(appEnv: env, account: account)
                    )
                }
            }
            return
        }

        router.showScreen(.push) { _ in
            ContactInfoScreen(viewModel: .init(
                appEnv: env,
                owner: viewModel.owner,
                peerJID: viewModel.chat.peerJID
            ))
        }
    }

    func showEncryptionDetails() {
        guard viewModel.supportsOMEMO else { return }
        router.showScreen(.fullScreenCover) { _ in
            OMEMOSecuritySheet(
                appEnv: env,
                owner: viewModel.owner,
                peerJID: viewModel.chat.peerJID
            )
        }
    }

    func updateJumpButton(_ isAtBottom: Bool) {
        let shouldShow = !isAtBottom
        guard showsJumpButton != shouldShow else { return }
        withAnimation(.easeOut(duration: 0.2)) {
            showsJumpButton = shouldShow
        }
    }
}

struct ChatAttachmentPayload: Identifiable {
    let id = UUID()
    let content: AttachmentContent

    var itemProvider: NSItemProvider {
        let type = UTType(mimeType: content.mediaType) ?? .data
        let provider = NSItemProvider()
        provider.suggestedName = content.name
        provider.registerDataRepresentation(
            forTypeIdentifier: type.identifier,
            visibility: .all
        ) { completion in
            completion(content.data, nil)
            return nil
        }
        return provider
    }
}

struct ChatAttachmentPreview: View {
    @Environment(\.dismiss) private var dismiss
    let payload: ChatAttachmentPayload

    var body: some View {
        ZStack(alignment: .topTrailing) {
            if let image = UIImage(data: payload.content.data) {
                ChatAttachmentZoomView(image: image)
                    .background(Color.black)
                    .ignoresSafeArea()
            } else {
                VStack(spacing: SharedStyle.Spacing.medium) {
                    Image(systemName: "doc.fill")
                        .font(.system(size: 64))
                        .foregroundStyle(SharedStyle.Colors.Elements.active)
                    Text(payload.content.name)
                        .font(SharedStyle.Fonts.body1)
                        .multilineTextAlignment(.center)
                    Text(payload.content.data.count.formatted(.byteCount(style: .file)))
                        .font(SharedStyle.Fonts.sub1)
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                }
                .padding()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .gradientBackground()
            }

            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.title)
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(.white)
            }
            .padding()
            .accessibilityLabel(.globalCancel)
        }
        .background(Color.black.ignoresSafeArea())
    }
}

private struct ChatAttachmentZoomView: UIViewRepresentable {
    let image: UIImage

    func makeUIView(context _: Context) -> ChatAttachmentZoomScrollView {
        let scrollView = ChatAttachmentZoomScrollView()
        scrollView.setImage(image)
        return scrollView
    }

    func updateUIView(_ scrollView: ChatAttachmentZoomScrollView, context _: Context) {
        scrollView.setImage(image)
    }
}

private final class ChatAttachmentZoomScrollView: UIScrollView, UIScrollViewDelegate {
    private let imageView = UIImageView()
    private var fittedBounds = CGSize.zero

    override init(frame: CGRect) {
        super.init(frame: frame)
        delegate = self
        backgroundColor = .black
        showsHorizontalScrollIndicator = false
        showsVerticalScrollIndicator = false
        contentInsetAdjustmentBehavior = .never
        decelerationRate = .fast
        imageView.contentMode = .scaleAspectFit
        addSubview(imageView)
        let recognizer = UITapGestureRecognizer(target: self, action: #selector(handleDoubleTap(_:)))
        recognizer.numberOfTapsRequired = 2
        addGestureRecognizer(recognizer)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if fittedBounds != bounds.size {
            fittedBounds = bounds.size
            updateZoomScales(reset: true)
        }
        centerImage()
    }

    func setImage(_ image: UIImage) {
        guard imageView.image !== image else { return }
        imageView.image = image
        imageView.frame = CGRect(origin: .zero, size: image.size)
        contentSize = image.size
        fittedBounds = .zero
        setNeedsLayout()
    }

    func viewForZooming(in _: UIScrollView) -> UIView? {
        imageView
    }

    func scrollViewDidZoom(_: UIScrollView) {
        centerImage()
    }

    @objc private func handleDoubleTap(_ recognizer: UITapGestureRecognizer) {
        if zoomScale > minimumZoomScale * 1.01 {
            setZoomScale(minimumZoomScale, animated: true)
            return
        }
        let targetScale = min(maximumZoomScale, minimumZoomScale * 2.5)
        let location = recognizer.location(in: imageView)
        let size = CGSize(
            width: bounds.width / targetScale,
            height: bounds.height / targetScale
        )
        zoom(
            to: CGRect(
                x: location.x - size.width / 2,
                y: location.y - size.height / 2,
                width: size.width,
                height: size.height
            ),
            animated: true
        )
    }

    private func updateZoomScales(reset: Bool) {
        guard
            bounds.width > 0,
            bounds.height > 0,
            imageView.bounds.width > 0,
            imageView.bounds.height > 0
        else {
            return
        }
        let widthScale = bounds.width / imageView.bounds.width
        let heightScale = bounds.height / imageView.bounds.height
        let fittedScale = min(widthScale, heightScale)
        minimumZoomScale = fittedScale
        maximumZoomScale = max(fittedScale * 5, fittedScale)
        if reset || zoomScale < minimumZoomScale || zoomScale > maximumZoomScale {
            setZoomScale(fittedScale, animated: false)
        }
    }

    private func centerImage() {
        let horizontalInset = max(0, (bounds.width - contentSize.width) / 2)
        let verticalInset = max(0, (bounds.height - contentSize.height) / 2)
        contentInset = UIEdgeInsets(
            top: verticalInset,
            left: horizontalInset,
            bottom: verticalInset,
            right: horizontalInset
        )
    }
}

struct ChatAttachmentActivityView: UIViewControllerRepresentable {
    let item: NSItemProvider

    func makeUIViewController(context _: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [item], applicationActivities: nil)
    }

    func updateUIViewController(_: UIActivityViewController, context _: Context) {}
}
