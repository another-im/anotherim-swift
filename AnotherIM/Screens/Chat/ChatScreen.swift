import SwiftUI

struct ChatScreen: View {
    @Environment(\.router) private var router
    @StateObject private var viewModel: ChatViewModel
    @FocusState private var isInputFocused: Bool

    @State private var inputHeight: CGFloat = 0
    @State private var securityStatusHeight: CGFloat = 0
    @State private var scrollCommand: ScrollEngineScrollCommand<ChatScreenItem.ID> = .none
    @State private var scrollCommandToken: UInt64 = 0
    @State private var showsEncryptionDetails = false
    @State private var showsJumpButton = false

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
        .sheet(isPresented: $showsEncryptionDetails) {
            ChatOMEMOSecuritySheet(viewModel: viewModel)
        }
        .overlay {
            if viewModel.isInitialLoading && viewModel.items.isEmpty {
                ProgressView()
            }
        }
        .overlay(alignment: .top) {
            errorView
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
                onRetry: {
                    viewModel.retry(container.message)
                },
                onPlaintextFallback: {
                    viewModel.fallbackToPlaintext(container.message)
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
            onChanged: viewModel.inputChanged,
            onSend: viewModel.sendText
        )
        .padding(.horizontal, UIConstants.Padding.default)
        .padding(.vertical, UIConstants.Padding.small)
        .background(.ultraThinMaterial)
        .onGeometryChange(for: CGFloat.self) { geometry in
            geometry.size.height
        } action: { newHeight in
            inputHeight = newHeight
        }
    }

    var securityStatusSurface: some View {
        ChatScreenSecurityStatusView(
            snapshot: viewModel.omemoDialog,
            isSynchronizing: viewModel.isOMEMOSynchronizing,
            action: {
                showsEncryptionDetails = true
            }
        )
        .onGeometryChange(for: CGFloat.self) { geometry in
            geometry.size.height
        } action: { newHeight in
            securityStatusHeight = newHeight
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

    @ViewBuilder
    var errorView: some View {
        if let error = viewModel.lastError {
            Text(error)
                .font(.body3)
                .foregroundStyle(Color.white)
                .padding(.horizontal, UIConstants.Padding.default)
                .padding(.vertical, UIConstants.Padding.small)
                .background(Color.Rainbow.red800, in: Capsule())
                .padding(.top, UIConstants.TopBar.height + securityStatusHeight + UIConstants.Padding.small)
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
