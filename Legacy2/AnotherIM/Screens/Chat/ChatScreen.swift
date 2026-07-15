import SwiftUI

struct ChatScreen: View {
    @Environment(\.router) private var router
    @StateObject private var viewModel: ChatViewModel
    @FocusState private var isInputFocused: Bool
    @State private var paginationAnchor: String?
    @State private var showsEncryptionDetails = false

    init(viewModel: ChatViewModel) {
        _viewModel = StateObject(wrappedValue: viewModel)
    }

    var body: some View {
        VStack(spacing: 0) {
            ChatScreenSecurityStatusView(
                snapshot: viewModel.omemoDialog,
                isSynchronizing: viewModel.isOMEMOSynchronizing,
                action: { showsEncryptionDetails = true }
            )
            .padding(.top, UIConstants.TopBar.height)

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 0) {
                        if viewModel.hasMore {
                            Button {
                                paginationAnchor = viewModel.messages.first?.localID
                                viewModel.loadOlder()
                            } label: {
                                if viewModel.isLoadingOlder {
                                    ProgressView()
                                } else {
                                    Image(systemName: "arrow.up.circle")
                                }
                            }
                            .padding()
                        }

                        ForEach(viewModel.messages) { message in
                            ChatScreenViewMessage(
                                message: message,
                                canRetry: viewModel.canRetry(message),
                                allowsPlaintextFallback: viewModel.allowsPlaintextFallback(message),
                                onRetry: { viewModel.retry(message) },
                                onPlaintextFallback: { viewModel.fallbackToPlaintext(message) }
                            )
                            .id(message.localID)
                        }
                    }
                    .padding(.top, UIConstants.Padding.small)
                    .padding(.bottom, UIConstants.Padding.small)
                }
                .defaultScrollAnchor(.bottom)
                .onChange(of: viewModel.messages.last?.localID) { _, localID in
                    guard let localID else { return }
                    withAnimation(.easeOut(duration: 0.2)) {
                        proxy.scrollTo(localID, anchor: .bottom)
                    }
                }
                .onChange(of: viewModel.messages.first?.localID) { _, _ in
                    guard let paginationAnchor else { return }
                    proxy.scrollTo(paginationAnchor, anchor: .top)
                    self.paginationAnchor = nil
                }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            ChatScreenInputBox(
                isFocused: $isInputFocused,
                isEnabled: viewModel.canSend,
                onChanged: viewModel.inputChanged,
                onSend: viewModel.sendText
            )
            .padding(.horizontal, UIConstants.Padding.default)
            .padding(.vertical, UIConstants.Padding.small)
            .background(.ultraThinMaterial)
        }
        .gradientBackground()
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
            }
        )
        .sheet(isPresented: $showsEncryptionDetails) {
            ChatOMEMOSecuritySheet(viewModel: viewModel)
        }
        .overlay {
            if viewModel.isInitialLoading && viewModel.messages.isEmpty {
                ProgressView()
            }
        }
        .overlay(alignment: .top) {
            if let error = viewModel.lastError {
                Text(error)
                    .font(.body3)
                    .foregroundStyle(Color.white)
                    .padding(.horizontal, UIConstants.Padding.default)
                    .padding(.vertical, UIConstants.Padding.small)
                    .background(Color.Rainbow.red800, in: Capsule())
                    .padding(.top, UIConstants.Padding.small)
            }
        }
        .task {
            await viewModel.start()
        }
        .onDisappear {
            viewModel.stop()
        }
    }
}
