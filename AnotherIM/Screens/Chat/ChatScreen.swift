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
                top: UIConstants.TopBar.height + securityStatusHeight,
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
            titleIcon: headerEncryptionIcon,
            titleIconAction: headerEncryptionAction,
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
                if viewModel.chat.peerJID != viewModel.owner, let calls = env.calls {
                    ChatCallButtons(
                        calls: calls,
                        owner: viewModel.owner,
                        peer: viewModel.chat.peerJID,
                        name: viewModel.title,
                        enabled: viewModel.canCall
                    )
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
        .task {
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
                container: container,
                canRetry: viewModel.canRetry(container.message),
                allowsPlaintextFallback: viewModel.allowsPlaintextFallback(container.message),
                attachmentStates: viewModel.attachmentStates,
                busyAttachmentIDs: viewModel.busyAttachmentIDs,
                onRetry: {
                    viewModel.retry(container.message)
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
            allowsAttachmentCaption: viewModel.allowsAttachmentCaption,
            attachments: viewModel.pendingAttachments,
            isPreparingAttachments: viewModel.isPreparingAttachments,
            onChanged: viewModel.inputChanged,
            onAddPhotos: viewModel.addPhotoAttachments,
            onAddFiles: viewModel.addFileAttachments,
            onRemoveAttachment: viewModel.removePendingAttachment,
            onPickerError: viewModel.reportAttachmentPickerError,
            onSend: viewModel.sendMessage
        )
        .padding(.horizontal, UIConstants.Padding.default)
        .padding(.vertical, UIConstants.Padding.small)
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
                        .foregroundStyle(Color.Material.Elements.active)
                        .frame(width: 44, height: 44)
                        .materialBackground(cornerRadius: UIConstants.CornerRadius.big)
                }
                .padding(.trailing, UIConstants.Padding.medium)
                .padding(.bottom, inputHeight + UIConstants.Padding.small)
            }
        }
    }

    func showConversationInfo() {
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
            ChatOMEMOSecuritySheet(viewModel: viewModel)
        }
    }

    func updateJumpButton(_ isAtBottom: Bool) {
        let shouldShow = !isAtBottom
        guard showsJumpButton != shouldShow else { return }
        withAnimation(.easeOut(duration: 0.2)) {
            showsJumpButton = shouldShow
        }
    }

    var headerEncryptionIcon: Image? {
        guard viewModel.supportsOMEMO else { return nil }
        return Image(systemName: viewModel.omemoHeaderIconName)
    }

    var headerEncryptionAction: (() -> Void)? {
        guard viewModel.supportsOMEMO else { return nil }
        return showEncryptionDetails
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
                VStack(spacing: UIConstants.Spacing.medium) {
                    Image(systemName: "doc.fill")
                        .font(.system(size: 64))
                        .foregroundStyle(Color.Material.Elements.active)
                    Text(payload.content.name)
                        .font(.body1)
                        .multilineTextAlignment(.center)
                    Text(payload.content.data.count.formatted(.byteCount(style: .file)))
                        .font(.sub1)
                        .foregroundStyle(Color.Material.Text.sub)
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
            .accessibilityLabel(L10n.Global.cancel)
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

private struct ChatCallButtons: View {
    @ObservedObject var calls: CallsModel
    let owner: BareJID
    let peer: BareJID
    let name: String
    let enabled: Bool

    var body: some View {
        HStack(spacing: UIConstants.Spacing.small) {
            SharedTopBarButton(
                image: Image(systemName: "phone.fill"),
                isEnabled: enabled && !calls.hasLiveCall
            ) {
                calls.startOutgoing(owner: owner, peer: peer, name: name, media: .audio)
            }
            SharedTopBarButton(
                image: Image(systemName: "video.fill"),
                isEnabled: enabled && !calls.hasLiveCall
            ) {
                calls.startOutgoing(owner: owner, peer: peer, name: name, media: .video)
            }
        }
    }
}
