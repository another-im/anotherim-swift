import SwiftUI

/// One message the search found: its chat's picture and name, when it was said, the line with the words
/// searched for in bold, and the rule from where the text starts, as a chat's row.
struct ChatListMessageHitRow: View {
    /// not observed: the picture observes its own pair
    let avatars: AvatarService
    let hit: ChatListMessageHit
    let chatName: String
    let isRoom: Bool
    let query: String
    let today: Date
    let onOpen: () -> Void

    var body: some View {
        Button(action: onOpen) {
            HStack(spacing: SharedStyle.Space.x12) {
                avatar
                VStack(alignment: .leading, spacing: SharedStyle.Space.x2) {
                    HStack(alignment: .firstTextBaseline, spacing: SharedStyle.Space.x6) {
                        Text(chatName)
                            .font(SharedStyle.Fonts.rowTitle)
                            .foregroundStyle(SharedStyle.Colors.Text.main)
                            .lineLimit(1)
                        Spacer(minLength: SharedStyle.Space.x8)
                        Text(dateFromMicroseconds(hit.message.timestamp).chatListDateString(referenceDate: today))
                            .font(SharedStyle.Fonts.rowDate)
                            .foregroundStyle(SharedStyle.Colors.Text.sub)
                            .fixedSize()
                    }
                    Text(Self.highlighted(ChatMessagePreview.text(for: hit.message, groupchat: isRoom, limit: 140), query: query))
                        .font(SharedStyle.Fonts.rowPreview)
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                        .lineLimit(SharedStyle.ChatList.previewLines, reservesSpace: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: .infinity, alignment: .top)
            }
            .padding(.horizontal, SharedStyle.Space.x16)
            .padding(.vertical, SharedStyle.ChatList.rowPadding)
            .overlay(alignment: .bottom) {
                KitRowSeparator(leadingInset: ChatListRow.textInset)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(KitRowButtonStyle())
    }

    @ViewBuilder private var avatar: some View {
        if let peer = try? BareJID(ChatEntry.stripJoin(hit.chatJID)) {
            KitAvatar(avatars: avatars, jid: peer, account: hit.owner, size: .chatList, name: chatName, isRoom: isRoom)
        } else {
            KitGlyphAvatar(systemImage: "bubble.left", seed: hit.chatJID, size: .chatList)
        }
    }

    /// the text with every place the query occurs, any case, in the primary colour and bold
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
