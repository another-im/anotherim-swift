import QuickLook
import SwiftfulRouting
import SwiftUI
import UIKit

struct ChatScreen: View {
    @Environment(\.router) private var router
    @StateObject private var viewModel: ChatViewModel
    @FocusState private var isInputFocused: Bool

    @State private var inputHeight: CGFloat = 0
    @State private var securityStatusHeight: CGFloat = 0
    @State private var scrollCommand: ScrollEngineScrollCommand<ChatScreenItem.ID> = .none
    @State private var scrollCommandToken: UInt64 = 0
    @State private var showsJumpButton = false
    @State private var previewURL: URL?
    @State private var sharePayload: ChatAttachmentSharePayload?

    init(viewModel: ChatViewModel) {
        _viewModel = StateObject(wrappedValue: viewModel)
    }

    var body: some View {
        ScrollEngineListView(
            items: viewModel.items,
            cellContent: cellContent,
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
            titleIcon: Image(systemName: viewModel.omemoHeaderIconName),
            titleIconAction: showEncryptionDetails,
            background: .material(.ultraThinMaterial),
            leading: {
                SharedTopBarButton(
                    image: Image(systemName: "chevron.left"),
                    action: {
                        router.dismissScreen()
                    }
                )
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
        .quickLookPreview($previewURL)
        .sheet(item: $sharePayload) { payload in
            ChatAttachmentActivityView(items: [payload.url])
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
                busyAttachmentIDs: viewModel.busyAttachmentIDs,
                onRetry: {
                    viewModel.retry(container.message)
                },
                onPlaintextFallback: {
                    viewModel.fallbackToPlaintext(container.message)
                },
                onOpenAttachment: { attachment in
                    Task {
                        previewURL = await viewModel.activateAttachment(attachment)
                    }
                },
                onShareAttachment: { attachment in
                    Task {
                        guard let url = await viewModel.materializeAttachment(attachment) else { return }
                        sharePayload = ChatAttachmentSharePayload(url: url)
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
                isSynchronizing: viewModel.isOMEMOSynchronizing,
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

    func showEncryptionDetails() {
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
}

private struct ChatAttachmentSharePayload: Identifiable {
    let id = UUID()
    let url: URL
}

private struct ChatAttachmentActivityView: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context _: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_: UIActivityViewController, context _: Context) {}
}
