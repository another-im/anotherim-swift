import another_xmpp_swift
import Combine
import Foundation
import SwiftUI

struct ConversationScreen: View {
    @Environment(\.router) var router

    @State private var firstIsVisible = true
    @State private var autoJump = false

    @State private var isSelectMode: Bool = false
    @State private var selectedMessageIds: Set<Message.ID> = []

    @State private var conversation: Conversation?
    @State private var messages: [Message] = []

    @State private var currentUserJid: String?
    @State private var statusText: String = ""

    @State private var showAttachmentsSelector = false
    
    @State private var showErrorAlert = false
    
    @State private var exportService = AssetExportService()
    @State private var fileManager = AnotherFileManager()
    
    @State private var maxAttachmentSizeBytes: Int?
    
    private var globalEncryptionOn: Bool {
        return UserData.General.Security.encryptionEnabled
    }
    
    private var isChatSecure: Bool {
        guard let currentUserJid, let conversation else { return false }
        guard let unsecureChats = UserData.Chats.List.unsecuredChats[currentUserJid] else {
            return globalEncryptionOn || true
        }
        
        let isSecure = !unsecureChats.contains(conversation.participantJid)
        
        return globalEncryptionOn || isSecure
    }

    @State private var statusItemState: StatusItemState = .hidden

    // оставить только булеву isLoading?
    enum StatusItemState {
        case hidden
        case loading
        case end

        static let kind: String = "StatusItemKind"
    }

    var body: some View {
        // Content
        VStack(spacing: 0) {
            // Msg list
            Group {
                if !messages.isEmpty {
                    ConversationCollectionContainer(
                        statusItemState: .constant(.hidden),
                        messages: messages
                    ) { message in
                        ConversationMessageRow(
                            message: message,
                            isSelectMode: $isSelectMode,
                            isSelected: Binding(
                                get: { selectedMessageIds.contains(message.id) },
                                set: { isSelected in
                                    if isSelected {
                                        selectedMessageIds.insert(message.id)
                                    } else {
                                        selectedMessageIds.remove(message.id)
                                    }
                                }
                            )
                        )
                    } onTopReached: {
                        Task {
                            print("check onTopReached")
                            await appStore.send(.conversation(.getMessages(dialogId: conversation?.id ?? "", anchor: messages.first?.anchor, anchorType: .backward)))
                        }
                    } onBottomReached: {
                        // make action
                    }
                    .ignoresSafeArea(.container, edges: .vertical)
                } else {
                    emptyChatView
                }
            }
            .onTapGesture {
                UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if !firstIsVisible {
                Button {
                    autoJump = true
                } label: {
                    ZStack {
                        Circle()
                            .fill(.ultraThinMaterial)
                        Image(systemName: "arrow.down")
                            .foregroundStyle(Color.Material.Elements.active)
                    }
                    .frame(width: 40, height: 40)
                    .shadow(color: .black.opacity(0.2), radius: 4)
                    .padding(.trailing, 8)
                    .padding(.bottom, 8)
                }
            }
        }
        .background(
            Color.Material.Background.light
                .ignoresSafeArea()
        )
        .safeAreaInset(edge: .top, spacing: 0) {
            let globalOff = !UserData.General.Security.encryptionEnabled
            let chatUnsecured = conversation.map { conversation in
                UserData.Chats.List.unsecuredChats[currentUserJid ?? ""]?.contains(conversation.participantJid) == true
            } ?? false

            if globalOff || chatUnsecured {
                EncryptionWarningView()
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            ConversationTextInput(autoJump: $autoJump, showAttachmentsView: $showAttachmentsSelector)
        }
        .navigationBarBackButtonHidden()
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                SharedNavBarButton(
                    image: Image(systemName: "chevron.left")
                ) {
                    router.dismissScreen()
                    Task {
                        await appStore.send(.conversation(.clearCurrent))
                    }
                }
            }

            ToolbarItem(placement: .principal) {
                VStack(spacing: 2) {
                    Text(conversation?.participantName ?? conversation?.participantJid ?? L10n.Conversation.title)
                        .font(.title2semibold)
                        .foregroundStyle(Color.Material.Text.main)
                        .lineLimit(1)

                    Text(statusText)
                        .font(.body3)
                        .foregroundStyle(Color.Material.Text.sub)
                }
            }

            ToolbarItem(placement: .topBarTrailing) {
                SharedAvatarView(
                    iconType: .charCircle(conversation?.participantJid ?? ""),
                    iconSize: .small
                )
                .onTapGesture {
                    router.showScreen(.push) { _ in
                        ConversationSettingsScreen()
                    }
                }
            }
        }
        .toolbarBackground(.ultraThinMaterial, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .sheet(isPresented: $showAttachmentsSelector) {
            // swiftlint:disable indentation_width
            if let currentUserJid = self.currentUserJid,
               let fileManager = self.fileManager {
                AttachmentPickerSheet(
                    exportService: exportService,
                    fileManager: fileManager,
                    isEncrypted: isChatSecure,
                    currentUserJid: currentUserJid,
                    maxSizeBytes: maxAttachmentSizeBytes,
                ) { attachmentURLType in
                    showAttachmentsSelector = false
                    print(attachmentURLType)
                }
                .presentationDetents([.fraction(2/3)])
                .ignoresSafeArea(.container, edges: .bottom)
                // swiftlint:enable indentation_width
            }
        }
        .task {
            statusText = L10n.Chat.Status.LastSeen.recently
            for await state in await appStore.stateStream() {
                currentUserJid = state.accounts.list.filter { $0.isSelected }.first?.bareJidStr
                conversation = state.conversation.current
                messages = state.conversation.messages
                
                maxAttachmentSizeBytes = state.accounts.maxAttachmentSizeBytes
            }
        }
        .onChange(of: statusItemState) { _, _ in
            statusText = statusItemState == .loading ? L10n.Chat.Status.loading : L10n.Chat.Status.LastSeen.recently
        }
        .task {
            for await container in exportService.containers {
                await appStore.send(.conversation(.sendAttachment(container)))
            }
        }
        .task {
            for await error in exportService.errors {
                showAttachmentErrorAlert()
            }
        }
    }
    
    private func showAttachmentErrorAlert() {
        router.showAlert(
            .alert,
            title: L10n.Conversation.Attachment.errorTitle,
            subtitle: L10n.Conversation.Attachment.errorMessage,
            alert: {
                Button(
                    role: .cancel,
                    action: {},
                    label: {
                        Text(L10n.Global.cancel)
                    }
                )
            })
    }

    private var emptyChatView: some View {
        ContentUnavailableView {
            Label(L10n.Conversation.Empty.title, systemImage: "eyes")
        } description: {
            Text(L10n.Conversation.Empty.subtitle)
        }
    }
}

private struct EncryptionWarningView: View {
    var body: some View {
        HStack {
            Spacer()

            HStack(spacing: UIConstants.defaultSpacing) {
                Image(systemName: "key.slash.fill")
                    .frame(width: 24, height: 24, alignment: .center)

                Text(L10n.Security.EncryptionEnabled.warning)
            }
            .font(.body2semibold)
            .foregroundStyle(Color.Material.Text.primaryButton)

            Spacer()
        }
        .padding(UIConstants.defaultSpacing)
        .background(Color.Rainbow.red800)
    }
}
