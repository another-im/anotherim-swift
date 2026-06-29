import another_xmpp
import SwiftUI
import UIKit

struct ChatListRow: View {
    @EnvironmentObject private var env: AppEnvironment
    @Environment(\.router) var router

    let owner: BareJID
    let chatSummary: ChatSummary
    let avatar: AvatarImage?

    @State private var isPinned: Bool = false
    @State private var isMuted: Bool = false
    @State private var isUnsecured: Bool = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: UIConstants.Spacing.default) {
                // Icon
                SharedAvatarView(
                    iconType: iconType,
                    iconSize: .medium
                )

                // Title and preview
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 4) {
                        Text(chatSummary.rawTitle)
                            .foregroundStyle(Color.Material.Text.main)
                            .font(.title2semibold)
                            .lineLimit(1)

                        if isMuted {
                            Image(systemName: "speaker.slash.fill")
                                .foregroundStyle(Color.Material.Elements.inactive)
                        }

                        if isUnsecured {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(Color.Rainbow.red800)
                        }
                    }

                    // Preview
                    Text(msgStr)
                        .foregroundStyle(Color.Material.Text.sub)
                        .font(.body2)
                        .lineLimit(1)
                }
                Spacer()

                // Last date
                VStack(alignment: .trailing) {
                    Text(dtStr)
                        .opacity(0.6)
                    Spacer()
                    if isPinned {
                        Image(systemName: "pin.fill")
                    }
                }
                .font(.body4)
                .foregroundStyle(Color.Material.Text.sub)
            }
            .padding(.horizontal, UIConstants.Padding.default)
            .padding(.vertical, UIConstants.Spacing.default)

            // Spacer line
            Rectangle()
                .frame(maxWidth: .infinity)
                .frame(height: 1)
                .foregroundStyle(Color.Material.Background.dark)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.Material.Background.light)
        .contextMenu(
            menuItems: {
                Section {
                    Button(L10n.ChatsList.Actions.sendMessage, systemImage: "message") {
                        openChat(owner: owner, chat: chatSummary)
                    }
                }
                Section {
                    Button {
                        setPin(!isPinned)
                    } label: {
                        if isPinned {
                            Label(L10n.ChatsList.Actions.unpin, systemImage: "pin.slash")
                        } else {
                            Label(L10n.ChatsList.Actions.pin, systemImage: "pin")
                        }
                    }
                    Button {
                        setMuted(!isMuted)
                    } label: {
                        if isMuted {
                            Label(L10n.ChatsList.Actions.unmute, systemImage: "bell.slash")
                        } else {
                            Label(L10n.ChatsList.Actions.mute, systemImage: "bell")
                        }
                    }
                    Button(role: .destructive) {} label: {
                        Label(L10n.ChatsList.Actions.delete, systemImage: "trash")
                    }
                }
            }
            // preview: {
            //     ConversationPreviewScreen()
            //         .frame(width: 400, height: 400)
            //         .task(id: conversation.id) {
            //             await appStore.send(.conversationsList(.openConversation(id: conversation.id)))
            //         }
            // }
        )
        .onTapGesture {
            openChat(owner: owner, chat: chatSummary)
        }
    }

    private var dtStr: String {
        if let date = chatSummary.lastMessage?.timestamp {
            return date.chatListDateString()
        } else {
            return ""
        }
    }

    private var msgStr: String {
        if let body = chatSummary.lastMessage?.body {
            return body
        } else if chatSummary.lastMessage?.kind == .attachment {
            return L10n.ChatsList.LastMsg.attachment
        } else {
            return L10n.ChatsList.LastMsg.noMessages
        }
    }

    private var iconType: SharedListRowIconType {
        guard let avatar, let image = UIImage(data: avatar.data) else {
            return .charCircle(chatSummary.rawTitle)
        }

        return .image(Image(uiImage: image), .clear)
    }

    private func openChat(owner: BareJID, chat: ChatSummary) {
        router.showScreen(.push) { _ in
            ChatScreen(
                viewModel: .init(
                    appEnv: env,
                    owner: owner,
                    chat: chat
                )
            )
        }
    }

    private func setPin(_ pin: Bool) {
        print(pin)
        // var map = UserData.Chats.List.pinnedChats
        // var set = map[userJid] ?? []
        //
        // if set.contains(conversation.id) {
        //     set.remove(conversation.id)
        // } else {
        //     guard Const.pinnedChatsLimit > set.count else {
        //         needShowPinAlert = true
        //         return
        //     }
        //
        //     set.insert(conversation.id)
        // }
        //
        // router.showStatusToast(
        //     .normal(
        //         iconName: pin ? "pin" : "pin.slash",
        //         title: pin ? L10n.ChatsList.Toast.pinned : L10n.ChatsList.Toast.unpinned
        //     )
        // )
        //
        // map[userJid] = set
        // UserData.Chats.List.pinnedChats = map
        //
        // isPinned = pin
        // onChanged()
    }

    private func setMuted(_ mute: Bool) {
        print(mute)
        // var map = UserData.Chats.List.mutedChats
        // var set = map[userJid] ?? []
        //
        // if set.contains(conversation.id) {
        //     set.remove(conversation.id)
        // } else {
        //     set.insert(conversation.id)
        // }
        //
        // map[userJid] = set
        // UserData.Chats.List.mutedChats = map
        //
        // isMuted = mute
        // onChanged()
    }
}
