import another_xmpp
import Foundation
import SwiftUI

struct ChatScreen: View {
    @Environment(\.router) private var router
    @EnvironmentObject private var env: AppEnvironment
    @StateObject private var viewModel: ChatViewModel

    @State private var inputHeight: CGFloat = 0
    @State private var securityStatusHeight: CGFloat = 0
    @State private var scrollCommand: ScrollEngineScrollCommand<ChatScreenItem.ID> = .none
    @State private var scrollCommandToken: UInt64 = 0
    @State private var showJumpButton: Bool = false

    @FocusState private var isInputFocused: Bool
    @State private var inputText = ""

    init(viewModel: ChatViewModel) {
        _viewModel = StateObject(wrappedValue: viewModel)
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollEngineListView(
                items: viewModel.items,
                cellContent: { item in item.body },
                isLoadingOlder: viewModel.isLoadingOlder,
                contentInsets: .init(
                    top: UIConstants.TopBar.height + securityStatusHeight,
                    left: 0,
                    bottom: inputHeight,
                    right: 0
                ),
                scrollCommand: scrollCommand,
                scrollCommandToken: scrollCommandToken,
                onReachedTop: {
                    viewModel.loadOlder()
                },
                onIsAtBottomChanged: { isAtBottom in
                    let shouldShowJumpButton = !isAtBottom
                    DispatchQueue.main.async {
                        guard showJumpButton != shouldShowJumpButton else { return }
                        withAnimation(.easeOut(duration: 0.2)) {
                            showJumpButton = shouldShowJumpButton
                        }
                    }
                }
            )
        }
        .ignoresSafeArea(.container, edges: [.top, .bottom])
        .safeAreaInset(edge: .bottom, spacing: 0) {
            ChatScreenInputBox(isFocused: $isInputFocused) { text in
                viewModel.sendText(text)
            }
            .padding(.horizontal, UIConstants.Padding.default)
            .padding(.vertical, UIConstants.Padding.small)
            .onGeometryChange(for: CGFloat.self) { geometry in
                geometry.size.height
            } action: { newHeight in
                inputHeight = newHeight
            }
        }
        .gradientBackground()
        .overlay {
            if showJumpButton {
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
                        .padding(.bottom, UIConstants.Padding.small)
                        .animation(.easeOut(duration: 0.2), value: showJumpButton)
                    }
                    .padding(.bottom, 60)
                }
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
            trailing: {
                if viewModel.canStartCall {
                    HStack(spacing: UIConstants.Spacing.small) {
                        SharedTopBarButton(
                            image: Image(systemName: "phone"),
                            action: {
                                viewModel.startCall(media: .audio)
                            }
                        )
                        SharedTopBarButton(
                            image: Image(systemName: "video"),
                            action: {
                                viewModel.startCall(media: .video)
                            }
                        )
                    }
                }
            },
            expandable: { _ in
                securityStatusSurface
            }
            // trailing: {
            //     SharedTopBarButton(
            //         image: Image(systemName: "gearshape"),
            //         action: {
            //             hideKeyboard()
            //             showConversationSettings()
            //         }
            //     )
            // }
        )
        .task {
            await viewModel.start()
        }
        .animation(.spring(response: 0.32, dampingFraction: 0.9), value: viewModel.securityStatus)
        .onChange(of: viewModel.securityStatus) { _, status in
            guard status == nil else { return }
            securityStatusHeight = 0
        }
        .onDisappear {
            viewModel.stop()
        }
    }

    @ViewBuilder private var securityStatusSurface: some View {
        if let securityStatus = viewModel.securityStatus {
            ChatScreenSecurityStatusView(securityStatus: securityStatus)
                .transition(.move(edge: .top).combined(with: .opacity))
                .onGeometryChange(for: CGFloat.self) { geometry in
                    geometry.size.height
                } action: { newHeight in
                    securityStatusHeight = newHeight
                }
        }
    }

    private func hideKeyboard() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }

    // private func showConversationSettings() {
    //     // Group settings are not wired yet.
    //     router.showScreen(.push) { _ in
    //         if let conversation, conversation.type == .group, let currentUserJid {
    //             GroupSettingsScreen(currentUserJid: currentUserJid, roomJid: conversation.id)
    //         } else {
    //             ConversationSettingsScreen()
    //         }
    //     }
    //
    //     router.showScreen(.push) { _ in
    //         ConversationSettingsScreen()
    //     }
    // }
}
