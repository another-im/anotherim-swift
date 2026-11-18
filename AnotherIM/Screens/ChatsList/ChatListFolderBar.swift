import SwiftUI

/// The folders as a row of capsules under the title, as Mail's and the
/// App Store's filters: the open one filled with the accent, the rest on
/// the system's quiet fill, each with how many of its chats wait (not on
/// All, whose count is the tab's badge). It scrolls sideways when the
/// user's own folders do not fit.
struct ChatListFolderBar: View {
    let folders: [ChatListFolder]
    let activeID: String
    let unreadCounts: [String: Int]
    let onSelect: (String) -> Void

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: SharedStyle.Spacing.small) {
                    ForEach(folders) { folder in
                        chip(folder)
                            .id(folder.id)
                    }
                }
                .padding(.horizontal, SharedStyle.Padding.default)
                .padding(.bottom, SharedStyle.Spacing.small)
            }
            .onChange(of: activeID) { _, id in
                withAnimation(.snappy) { proxy.scrollTo(id) }
            }
        }
        // The capsules grow with the text, up to where a row of them still reads.
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }

    private func chip(_ folder: ChatListFolder) -> some View {
        let isActive = folder.id == activeID
        let count = folder.id == ChatListFolder.allID ? 0 : unreadCounts[folder.id] ?? 0
        return Button {
            onSelect(folder.id)
        } label: {
            HStack(spacing: 5) {
                Text(folder.title)
                    .lineLimit(1)
                if count > 0 {
                    Text(count, format: .number)
                        .monospacedDigit()
                        .foregroundStyle(isActive ? AnyShapeStyle(.white.opacity(0.8)) : AnyShapeStyle(.secondary))
                }
            }
            .font(SharedStyle.Fonts.subheadline.weight(.medium))
            .foregroundStyle(isActive ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .background {
                Capsule()
                    .fill(isActive ? AnyShapeStyle(SharedStyle.Colors.Elements.activeFill) : AnyShapeStyle(.fill.tertiary))
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .animation(.snappy(duration: 0.18), value: isActive)
        .accessibilityAddTraits(isActive ? .isSelected : [])
        .accessibilityValue(count > 0 ? String(localized: "ChatsList.folder.unreadCount", defaultValue: "\(count) unread") : "")
    }
}

/// One message the search found: the chat's avatar and name, when it was
/// said, and the line with the words searched for in bold.
struct ChatListMessageHitRow: View {
    /// Not observed: the picture observes its own pair (`PeerAvatarView`).
    let avatars: AvatarService
    let hit: ChatListMessageHit
    let chatName: String
    let isRoom: Bool
    let query: String
    let onOpen: () -> Void

    private var peer: BareJID? {
        try? BareJID(ChatEntry.stripJoin(hit.chatJID))
    }

    var body: some View {
        Button(action: onOpen) {
            HStack(spacing: SharedStyle.Spacing.default) {
                if let peer {
                    PeerAvatarView(avatars: avatars, jid: peer, account: hit.owner, iconSize: .medium, letterSource: chatName)
                } else {
                    SharedAvatarView(iconType: .none, iconSize: .medium, letterSource: chatName)
                }
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Text(chatName)
                            .font(SharedStyle.Fonts.callout.weight(.semibold))
                            .foregroundStyle(SharedStyle.Colors.Text.main)
                            .lineLimit(1)
                        Spacer()
                        Text(dateFromMicroseconds(hit.message.timestamp).chatListDateString())
                            .font(SharedStyle.Fonts.caption)
                            .foregroundStyle(SharedStyle.Colors.Text.sub)
                    }
                    Text(ChatListMessageHitRow.highlighted(preview, query: query))
                        .font(SharedStyle.Fonts.callout)
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                        .lineLimit(2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(.horizontal, SharedStyle.Padding.default)
            .padding(.vertical, SharedStyle.Spacing.default)
            .background(SharedStyle.Colors.Background.light)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .overlay(alignment: .bottom) {
            Rectangle()
                .frame(height: 1)
                .foregroundStyle(SharedStyle.Colors.Background.dark)
        }
    }

    private var preview: String {
        ChatMessagePreview.text(for: hit.message, groupchat: isRoom, limit: 140)
    }

    /// The text with every place the query occurs, any case, in the primary colour and semibold.
    static func highlighted(_ text: String, query: String) -> AttributedString {
        var result = AttributedString(text)
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return result }
        var searchStart = text.startIndex
        while searchStart < text.endIndex,
              let found = text.range(of: needle, options: [.caseInsensitive, .diacriticInsensitive], range: searchStart..<text.endIndex)
        {
            if let lower = AttributedString.Index(found.lowerBound, within: result),
               let upper = AttributedString.Index(found.upperBound, within: result)
            {
                result[lower..<upper].inlinePresentationIntent = .stronglyEmphasized
                result[lower..<upper].foregroundColor = SharedStyle.Colors.Text.main
            }
            searchStart = found.upperBound
        }
        return result
    }
}
