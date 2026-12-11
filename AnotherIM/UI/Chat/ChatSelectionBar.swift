import SwiftUI

/// Selection mode's acts in the composer's place, each a glyph over its word: Reply, Forward…, Copy, Retry for a
/// lone failed send, Delete; dimmed where not every picked message allows it.
struct ChatSelectionBar: View {
    let actions: ChatSelectionActions
    let onReply: () -> Void
    let onForward: () -> Void
    let onCopy: () -> Void
    let onDelete: () -> Void
    let onRetry: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            item(String(localized: .chatMessageActionsReply), "arrowshape.turn.up.left", actions.reply, "chat.selection.reply", onReply)
            item(String(localized: "Chat.message.actions.forward", defaultValue: "Forward…"), "arrowshape.turn.up.right", actions.forward, "chat.selection.forward", onForward)
            item(String(localized: .chatMessageActionsCopy), "document.on.document", actions.copy, "chat.selection.copy", onCopy)
            if actions.retry {
                item(String(localized: .chatMessageActionsRetry), "paperplane", true, "chat.selection.retry", onRetry)
            }
            item(String(localized: "Chat.message.actions.delete", defaultValue: "Delete"), "trash", actions.delete, "chat.selection.delete", onDelete, destructive: true)
        }
    }

    private func item(
        _ title: String,
        _ systemImage: String,
        _ enabled: Bool,
        _ identifier: String,
        _ action: @escaping () -> Void,
        destructive: Bool = false
    ) -> some View {
        Button(action: action) {
            VStack(spacing: SharedStyle.Space.x2) {
                Image(systemName: systemImage)
                    .font(SharedStyle.Fonts.glyph)
                    .frame(height: SharedStyle.Fonts.element(SharedStyle.Space.x24))
                Text(title)
                    .font(SharedStyle.Fonts.caption2)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .foregroundStyle(destructive ? SharedStyle.Colors.Status.red : SharedStyle.Colors.Elements.active)
            .frame(maxWidth: .infinity, minHeight: SharedStyle.Size.hitTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : SharedStyle.Dim.muted)
        .accessibilityLabel(title)
        .accessibilityIdentifier(identifier)
    }
}

/// Who `@…` could mean, floating over the composer on glass: the members, then "Everyone in the group" for
/// `@all`. It never changes the list's insets.
struct ChatMentionSuggestions: View {
    static let everyoneLabel = String(localized: "Rooms.mention.everyone", defaultValue: "Everyone in the group")

    let candidates: [MentionCandidate]
    var offersEveryone = false
    let colorOf: (String) -> Color?
    let onPick: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(candidates) { candidate in
                row(picking: candidate.nick) {
                    Circle()
                        .fill(colorOf(candidate.nick) ?? SharedStyle.Colors.Elements.inactive)
                        .frame(width: SharedStyle.Fonts.element(SharedStyle.Space.x8), height: SharedStyle.Fonts.element(SharedStyle.Space.x8))
                    Text(candidate.nick)
                        .font(SharedStyle.Fonts.body)
                        .foregroundStyle(candidate.isPresent ? SharedStyle.Colors.Text.main : SharedStyle.Colors.Text.sub)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    if let mark = RoomPeople.Mark(rank: candidate.rank), mark != .participant {
                        KitTag(text: mark.mentionLabel)
                    }
                }
                .accessibilityLabel(String(localized: "Rooms.mention.accessibility", defaultValue: "Mention \(candidate.nick)"))
            }
            if offersEveryone {
                row(picking: RoomMentions.everyoneToken) {
                    Image(systemName: "person.3.fill")
                        .font(SharedStyle.Fonts.caption)
                        .foregroundStyle(SharedStyle.Colors.Elements.active)
                    Text(Self.everyoneLabel)
                        .font(SharedStyle.Fonts.body)
                        .foregroundStyle(SharedStyle.Colors.Text.main)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    Text(verbatim: "@\(RoomMentions.everyoneToken)")
                        .font(SharedStyle.Fonts.caption)
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                }
            }
        }
        .padding(.vertical, SharedStyle.Space.x4)
        .kitGlass(in: RoundedRectangle(cornerRadius: SharedStyle.Radius.medium, style: .continuous))
    }

    private func row(picking value: String, @ViewBuilder content: () -> some View) -> some View {
        Button { onPick(value) } label: {
            HStack(spacing: SharedStyle.Space.x8) { content() }
                .padding(.horizontal, SharedStyle.Space.x12)
                .frame(minHeight: SharedStyle.Size.hitTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(KitRowButtonStyle())
    }
}
