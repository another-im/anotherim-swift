import SwiftfulRouting
import SwiftUI

/// One chat row: avatar, name, the last message (or the draft, NOTIFY.md §3),
/// the unread badge with the crossed bell of a muted chat (NOTIFY.md §2), and
/// the context menu with Mute / Unmute, Pin, Block / Unblock. Its measures
/// are the layout's (ChatListRowStyle: MobileChatListRowStyle,
/// DesktopChatListRowStyle).
struct ChatListRow: View {
    @EnvironmentObject private var env: AppEnvironment
    @Environment(\.router) private var router
    @Environment(\.chatPane) private var chatPane
    @Environment(\.openChatKey) private var openChatKey
    @Environment(\.appLayout) private var layout
    @ObservedObject var avatars: AvatarService

    let item: ChatListItem
    let displayName: String
    let isBlocked: Bool
    let onMute: (MuteChoice) -> Void
    let onUnmute: () -> Void
    let onPin: (Bool) -> Void
    let onBlock: (() -> Void)?
    let onUnblock: (() -> Void)?
    var onLeaveRoom: (() -> Void)?
    var onAcceptInvite: (() -> Void)?
    var onDeclineInvite: (() -> Void)?

    private var entry: ChatEntry { item.entry }
    private var isMuted: Bool { entry.isMuted() }
    private var style: ChatListRowStyle { layout == .desktop ? .desktop : .mobile }
    @State private var isHovered = false

    var body: some View {
        HStack(spacing: style.avatarGap) {
            SharedAvatarView(
                iconType: iconType,
                iconSize: style.avatarSize,
                letterSource: item.isSelfChat ? nil : displayName
            )

            VStack(alignment: .leading, spacing: style.lineSpacing) {
                HStack(spacing: 6) {
                    Text(displayName)
                        .foregroundStyle(nameColor)
                        .font(SharedStyle.Fonts.title2semibold)
                        .italic(entry.isRoom && entry.roomState == "joining")
                        .lineLimit(1)

                    if entry.isRoom {
                        Image(systemName: "person.3.fill")
                            .font(SharedStyle.Fonts.sub1)
                            .foregroundStyle(SharedStyle.Colors.Text.sub)
                            .accessibilityLabel(String(localized: "ChatsList.group", defaultValue: "Group"))
                    }

                    if entry.pinned > 0 {
                        Image(systemName: "pin.fill")
                            .font(SharedStyle.Fonts.sub2)
                            .foregroundStyle(SharedStyle.Colors.Text.sub)
                            .accessibilityLabel(String(localized: "ChatsList.pinned", defaultValue: "Pinned"))
                    }

                    Spacer()

                    deliveryStatus

                    if let date = entry.lastActivityDate {
                        Text(date.chatListDateString())
                            .font(SharedStyle.Fonts.body4)
                            .foregroundStyle(SharedStyle.Colors.Text.sub)
                    }
                }

                HStack(spacing: 6) {
                    if entry.invited, let onAcceptInvite, let onDeclineInvite {
                        Text(String(localized: "Rooms.invite.title", defaultValue: "Group invitation"))
                            .foregroundStyle(SharedStyle.Colors.Elements.active)
                            .font(SharedStyle.Fonts.body2)
                            .lineLimit(1)
                        Spacer()
                        Button(String(localized: "Rooms.invite.accept", defaultValue: "Join"), action: onAcceptInvite)
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                        Button(String(localized: "Rooms.invite.decline", defaultValue: "Decline"), role: .destructive, action: onDeclineInvite)
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                    } else if hasDraft {
                        draftLine
                    } else {
                        if style.showsPadlock {
                            encryptionStatusView
                        }
                        Text(previewText)
                            .foregroundStyle(SharedStyle.Colors.Text.sub)
                            .font(style.previewFont)
                            .lineLimit(style.previewLines, reservesSpace: style.previewLines > 1)
                            .multilineTextAlignment(.leading)
                    }

                    Spacer()

                    if isBlocked {
                        Image(systemName: "hand.raised.fill")
                            .font(SharedStyle.Fonts.body4)
                            .foregroundStyle(SharedStyle.Colors.Text.sub)
                            .accessibilityLabel(String(localized: "Chat.status.blocked"))
                    }

                    if entry.unreadMentions > 0 {
                        Text("@")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(Color.white)
                            .frame(width: 18, height: 18)
                            .background(SharedStyle.Colors.Elements.active, in: Circle())
                            .opacity(isMuted ? 0.45 : 1)
                            .accessibilityLabel(String(localized: "ChatsList.mentioned", defaultValue: "Mentioned"))
                    }

                    if isMuted {
                        Image(systemName: "bell.slash.fill")
                            .font(SharedStyle.Fonts.body4)
                            .foregroundStyle(SharedStyle.Colors.Text.sub)
                            .accessibilityLabel(String(localized: "ChatsList.muted", defaultValue: "Muted"))
                    }

                    if entry.unread > 0 {
                        SharedUnreadBadge(count: UInt64(entry.unread))
                            .opacity(isMuted ? 0.45 : 1)
                    }
                }
            }
        }
        .padding(.horizontal, style.horizontalPadding)
        .padding(.vertical, style.verticalPadding)
        .background {
            RoundedRectangle(cornerRadius: style.cornerRadius, style: .continuous)
                .fill(highlight)
        }
        .padding(.horizontal, style.inset)
        .background(SharedStyle.Colors.Background.light)
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .onTapGesture(perform: openChat)
        .task {
            if let peer = item.peer {
                await avatars.request(peer, account: item.owner)
            }
        }
        .contextMenu {
            menuContent
        }
        .overlay(alignment: .bottom) {
            if style.separators {
                Rectangle()
                    .frame(height: 1)
                    .foregroundStyle(SharedStyle.Colors.Background.dark)
            }
        }
    }

    @ViewBuilder private var menuContent: some View {
        Button(String(localized: .chatsListActionsSendMessage), systemImage: "message", action: openChat)

        Button(
            entry.pinned > 0
                ? String(localized: "ChatsList.actions.unpin", defaultValue: "Unpin")
                : String(localized: "ChatsList.actions.pin", defaultValue: "Pin"),
            systemImage: entry.pinned > 0 ? "pin.slash" : "pin"
        ) {
            onPin(entry.pinned == 0)
        }

        if !item.isSelfChat {
            MuteMenuContent(isMuted: isMuted, onMute: onMute, onUnmute: onUnmute)
        }

        if entry.isRoom {
            if let onLeaveRoom {
                Button(
                    String(localized: "Rooms.leave", defaultValue: "Leave group"),
                    systemImage: "rectangle.portrait.and.arrow.right",
                    role: .destructive,
                    action: onLeaveRoom
                )
            }
        } else if let onUnblock, isBlocked {
            Button(
                String(localized: "ChatsList.actions.unblock", defaultValue: "Unblock contact"),
                systemImage: "hand.raised.slash",
                action: onUnblock
            )
        } else if let onBlock {
            Button(
                String(localized: "ChatsList.actions.block"),
                systemImage: "hand.raised.fill",
                role: .destructive,
                action: onBlock
            )
        }
    }

    @ViewBuilder private var deliveryStatus: some View {
        if let last = entry.lastMessage, last.isOutgoing, !last.retracted, last.call == nil {
            SharedMessageDeliveryIndicator(serverStatus: last.serverStatus, remoteStatus: last.remoteStatus)
        }
    }

    @ViewBuilder private var encryptionStatusView: some View {
        if let last = entry.lastMessage, !last.retracted, last.call == nil {
            Image(systemName: last.isEncrypted ? "lock.fill" : "lock.open")
                .font(SharedStyle.Fonts.body4)
                .foregroundStyle(last.isEncrypted ? SharedStyle.Colors.Elements.active : SharedStyle.Colors.Elements.inactive)
                .accessibilityLabel(
                    last.isEncrypted
                        ? String(localized: .chatsListStatusEncryptionEncrypted)
                        : String(localized: .chatsListStatusEncryptionPlaintext)
                )
        }
    }

    /// NOTIFY.md §3: "Draft:" and the first line, tinted, in place of the last message.
    private var draftLine: some View {
        HStack(spacing: 4) {
            Text(String(localized: "ChatsList.draft", defaultValue: "Draft:"))
                .foregroundStyle(SharedStyle.Colors.Status.red)
            Text(firstDraftLine)
                .foregroundStyle(SharedStyle.Colors.Text.sub)
        }
        .font(style.previewFont)
        .lineLimit(1)
    }

    /// The open chat's tint (the desktop layout), else the pointer's.
    private var highlight: Color {
        if let peer = item.peer, openChatKey == ChatPaneModel.ChatKey(owner: item.owner, peer: peer) {
            return style.selectedTint
        }
        return style.hoverTint && isHovered ? SharedStyle.Colors.Text.sub.opacity(0.08) : .clear
    }

    private var hasDraft: Bool {
        !entry.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var firstDraftLine: String {
        let trimmed = entry.draft.trimmingCharacters(in: .whitespacesAndNewlines)
        return String(trimmed.split(whereSeparator: \.isNewline).first ?? Substring(trimmed))
    }

    /// A room's join state on its name, as web colours it: refused red,
    /// cut off orange, not (yet) in grey.
    private var nameColor: Color {
        guard entry.isRoom else { return SharedStyle.Colors.Text.main }
        switch entry.roomState {
        case "error": return SharedStyle.Colors.Status.red
        case "disconnected": return SharedStyle.Colors.Status.orange
        case "idle", "joining": return SharedStyle.Colors.Text.sub
        default: return SharedStyle.Colors.Text.main
        }
    }

    private var iconType: SharedListRowIconType {
        guard let peer = item.peer else { return .none }
        return avatars.iconType(for: peer, account: item.owner)
    }

    private var previewText: String {
        guard entry.lastMessage != nil else {
            return String(localized: .chatsListLastMsgNoMessages)
        }
        let text = ChatMessagePreview.text(for: entry, limit: 60 * style.previewLines)
        return text.isEmpty ? String(localized: .chatsListLastMsgMessage) : text
    }

    private func openChat() {
        guard let peer = item.peer else { return }
        router.showChat(in: chatPane, owner: item.owner, peer: peer) {
            ChatScreen(viewModel: ChatViewModel(
                appEnv: env,
                owner: item.owner,
                peer: peer,
                entry: entry,
                displayName: displayName
            ))
        }
    }
}

/// A chat row's measures, the layout's own.
struct ChatListRowStyle {
    let avatarSize: SharedListRowIconSize
    let avatarGap: CGFloat
    let lineSpacing: CGFloat
    let horizontalPadding: CGFloat
    let verticalPadding: CGFloat
    let previewFont: Font
    /// A hairline under each row.
    let separators: Bool
    /// A tint under the pointer.
    let hoverTint: Bool
    /// The last message's padlock before its preview.
    let showsPadlock: Bool
    /// How many lines the last message may take.
    let previewLines: Int
    /// Room between the row's highlight and the list's edges, and the
    /// highlight's corners: 0 for a row drawn edge to edge.
    let inset: CGFloat
    let cornerRadius: CGFloat
    /// Under the chat open beside the list.
    let selectedTint: Color
}

// MARK: - Preview text

/// The one-line preview of a chat's last message, the Qt/JS `messagePreview`
/// rule: "You: …" for our own, "Message deleted", "Photo", the file name,
/// "Voice message", "App: name", the call phrases, "Forwarded: …".
enum ChatMessagePreview {
    static func text(for entry: ChatEntry, limit: Int = 60) -> String {
        guard let message = entry.lastMessage else { return "" }
        return text(for: message, groupchat: entry.groupchat, limit: limit)
    }

    static func text(for message: TackyMessage, groupchat: Bool = false, limit: Int = 60) -> String {
        let call = message.call
        var text: String
        if message.retracted {
            text = String(localized: .chatMessageDeleted)
        } else if let call {
            text = callPreview(call)
        } else {
            text = message.body
            if text.isEmpty, message.content?.type == .media {
                text = attachmentPreview(message.attachments)
            }
        }
        text = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        if !text.isEmpty, call == nil, !message.retracted, message.isForward {
            text = String(localized: "ChatsList.preview.forwarded", defaultValue: "Forwarded: \(text)")
        }
        if text.count > limit {
            text = String(text.prefix(limit - 1)) + "…"
        }
        var who = ""
        if call == nil {
            if message.isOutgoing {
                who = String(localized: .chatMessageYou)
            } else if groupchat {
                let nick = message.nick.isEmpty
                    ? String(message.fromJID.split(separator: "/", maxSplits: 1).dropFirst().first ?? "")
                    : message.nick
                who = nick
            }
        }
        return !who.isEmpty && !text.isEmpty ? "\(who): \(text)" : text
    }

    /// A caption-less attachment list: "Photo", the file's name, or a count.
    static func attachmentPreview(_ attachments: [TackyAttachment]) -> String {
        guard let first = attachments.first else { return "" }
        if attachments.count > 1 {
            return String(localized: "ChatsList.preview.attachments", defaultValue: "\(attachments.count) attachments")
        }
        if first.kind == "voice" {
            return String(localized: "ChatsList.preview.voice", defaultValue: "Voice message")
        }
        if first.kind == "video_note" {
            return String(localized: "ChatsList.preview.videoNote", defaultValue: "Video message")
        }
        if first.type == "image" {
            return String(localized: "ChatsList.preview.photo", defaultValue: "Photo")
        }
        return first.name.isEmpty ? String(localized: .chatAttachmentsFile) : first.name
    }

    /// How a logged call went, in the words the call log row uses, short.
    static func callPreview(_ call: TackyCallLog) -> String {
        let glyph = call.video ? "\u{1F4F9}" : "\u{260E}"
        return "\(glyph) \(callPhrase(call))"
    }

    static func callPhrase(_ call: TackyCallLog) -> String {
        switch call.state {
        case .missed:
            return String(localized: "Calls.log.missed", defaultValue: "Missed call")

        case .unanswered:
            return String(localized: "Calls.log.noAnswer", defaultValue: "No answer")

        case .declined:
            return call.outgoing
                ? String(localized: "Calls.log.declinedByContact", defaultValue: "Call declined by contact")
                : String(localized: "Calls.log.declined", defaultValue: "Call declined")

        case .failed:
            return String(localized: "Calls.log.failed", defaultValue: "Call failed")

        case .otherDevice:
            return String(localized: "Calls.log.otherDevice", defaultValue: "Answered on another device")

        case .ended:
            return call.outgoing
                ? String(localized: "Calls.log.outgoing", defaultValue: "Outgoing call")
                : String(localized: "Calls.log.incoming", defaultValue: "Incoming call")
        }
    }
}
