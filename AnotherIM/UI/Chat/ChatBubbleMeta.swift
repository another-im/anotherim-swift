import SwiftUI

/// The bubble's marks: the time, edited, pinned, the timer, the padlock and the ticks (style guide 4а); in one line
/// while they fit.
struct ChatBubbleMeta: View {
    @Environment(\.colorSchemeContrast) private var contrast

    let message: TackyMessage
    let isPinned: Bool
    let readBy: ChatReadBy
    let tint: Color

    /// libtacky's stamp of the correction shown (the server's, else its arrival; never the sender's), 0 for none
    private var edited: String {
        guard message.editedTimestamp > 0 else { return String(localized: .chatMessageEdited) }
        let when = ChatDateFormatting.editedWhen(dateFromMicroseconds(message.editedTimestamp), message: message.date)
        return String(localized: "Chat.message.editedAt", defaultValue: "edited \(when)")
    }

    var body: some View {
        ChatBubbleLines(alignment: .trailing) {
            Text(ChatDateFormatting.timeOfDayFormatter.string(from: message.date))
                .foregroundStyle(tint.opacity(0.7))
            // a live location's moves are corrections of its row, not edits
            if message.edited && !message.retracted && message.location == nil {
                Text(edited)
                    .foregroundStyle(tint.opacity(0.7))
            }
            if isPinned {
                ChatPinGlyph(color: tint)
            }
            if message.isDisappearing && !message.retracted {
                ChatTimerPie(ttl: message.ttl, expiresAt: message.expiresAt, color: tint.opacity(0.7))
            }
            // a secret chat is encrypted all through: its lock is in the header
            if message.isEncrypted && message.encryption != "otr" && !message.retracted {
                Image(systemName: "lock.fill")
                    .foregroundStyle(tint)
                    .accessibilityLabel(String(localized: "Chat.message.encrypted", defaultValue: "Encrypted"))
            }
            if let delivery = MessageDelivery.of(message) {
                // faint until read, the read pair at full strength
                SharedMessageDeliveryIndicator(
                    delivery: delivery,
                    color: tint.opacity(SharedMessageDeliveryIndicator.unreadOpacity(contrast)),
                    readColor: tint,
                    readBy: readBy
                )
            }
        }
        .font(SharedStyle.Fonts.messageMeta)
        .multilineTextAlignment(.trailing)
    }
}

// MARK: - Reactions

/// One kind of reaction on a row: its emoji, how many gave it, whether we did, and who (JIDs or `room/nick`).
struct ChatReactionKind: Equatable {
    let emoji: String
    let count: Int
    let mine: Bool
    var reactors: [String] = []
    /// those of them whose reaction came in the clear on an encrypted message
    var unsealed: [String] = []

    /// "👍 2, not end-to-end encrypted"
    var spoken: String { Self.spoken("\(emoji) \(count)", unsealed: !unsealed.isEmpty) }

    static func spoken(_ words: String, unsealed: Bool) -> String {
        unsealed ? words + ", " + String(localized: "Chat.reaction.unsealed", defaultValue: "not end-to-end encrypted") : words
    }

    /// most given first, an even count by the emoji
    static func kinds(_ reactions: [String: TackyReaction]) -> [ChatReactionKind] {
        reactions
            .filter { !$0.value.reactors.isEmpty || $0.value.mine }
            .map {
                ChatReactionKind(
                    emoji: $0.key,
                    count: max($0.value.reactors.count, $0.value.mine ? 1 : 0),
                    mine: $0.value.mine,
                    reactors: $0.value.reactors,
                    unsealed: $0.value.unsealed
                )
            }
            .sorted { $0.count != $1.count ? $0.count > $1.count : $0.emoji < $1.emoji }
    }
}

/// The reactions on the bubble's foot: each kind its emoji and count, ours tinted, a tap toggling ours; three
/// kinds stand side by side where they fit and the rest fold into "+N", whose tap lists them all. Who gave a kind shows on
/// hover where there is a pointer, and in its menu on a long press, with whose came in the clear on an encrypted
/// message; such a kind has an open lock.
struct ChatReactions: View {
    static let shownKinds = 3

    let kinds: [ChatReactionKind]
    let canReact: Bool
    /// the bubble's words' colour, for our own reaction's count
    let tint: Color
    let onReact: (String) -> Void
    var reactorName: (String) -> String = { $0 }

    var body: some View {
        let shown = kinds.prefix(kinds.count > Self.shownKinds ? Self.shownKinds - 1 : Self.shownKinds)
        let folded = kinds.dropFirst(shown.count)
        ChatBubbleLines(alignment: .leading) {
            ForEach(Array(shown), id: \.emoji) { kind in
                Button {
                    if canReact { onReact(kind.emoji) }
                } label: {
                    chip(mine: kind.mine, unsealed: !kind.unsealed.isEmpty) {
                        Text(kind.emoji)
                            .font(SharedStyle.Fonts.subheadline)
                        Text(kind.count.formatted())
                            .font(SharedStyle.Fonts.caption2)
                            .monospacedDigit()
                            .foregroundStyle(kind.mine ? tint : SharedStyle.Colors.Text.sub)
                    }
                }
                .buttonStyle(.plain)
                .help(names(kind))
                .kitHoldMenu { kindEntries(kind) }
                .accessibilityLabel(kind.spoken)
                .accessibilityHint(names(kind))
                .accessibilityAddTraits(kind.mine ? .isSelected : [])
            }
            if !folded.isEmpty {
                let unsealed = folded.contains { !$0.unsealed.isEmpty }
                KitMenuButton(entries: { foldedEntries }, label: {
                    chip(mine: folded.contains(where: \.mine), unsealed: unsealed) {
                        Text(verbatim: "+\(folded.count)")
                            .font(SharedStyle.Fonts.caption2)
                            .monospacedDigit()
                            .foregroundStyle(folded.contains(where: \.mine) ? tint : SharedStyle.Colors.Text.sub)
                    }
                })
                .accessibilityLabel(ChatReactionKind.spoken("+\(folded.count)", unsealed: unsealed))
            }
        }
    }

    /// who gave it, whose came in the clear, then Take back or React too
    func kindEntries(_ kind: ChatReactionKind) -> [KitMenuEntry] {
        var entries: [KitMenuEntry] = [.note("names", names(kind))] + unsealedNote([kind])
        if canReact {
            entries.append(.separator("names"))
            entries.append(.item(KitMenuItem(
                id: "react",
                title: kind.mine
                    ? String(localized: "Chat.reaction.remove", defaultValue: "Take back \(kind.emoji)")
                    : String(localized: "Chat.reaction.add", defaultValue: "React \(kind.emoji) too")
            ) {
                onReact(kind.emoji)
            }))
        }
        return entries
    }

    var foldedEntries: [KitMenuEntry] {
        kinds.map { kind in
            .item(KitMenuItem(id: kind.emoji, title: "\(kind.emoji) \(names(kind))", isChecked: kind.mine, isEnabled: canReact) {
                onReact(kind.emoji)
            })
        } + unsealedNote(kinds)
    }

    private func unsealedNote(_ kinds: [ChatReactionKind]) -> [KitMenuEntry] {
        var reactors: [String] = []
        for reactor in kinds.flatMap(\.unsealed) where !reactors.contains(reactor) { reactors.append(reactor) }
        guard !reactors.isEmpty else { return [] }
        let whose = names(reactors, mine: reactors.contains { reactorName($0) == String(localized: .chatMessageYou) })
        return [.note("unsealed", String(localized: "Chat.reaction.unsealedBy", defaultValue: "Not end-to-end encrypted: \(whose)"))]
    }

    private func names(_ kind: ChatReactionKind) -> String {
        names(kind.reactors, mine: kind.mine)
    }

    /// "You, Ann, Reed": ours first, as "You"
    private func names(_ reactors: [String], mine: Bool) -> String {
        var names = reactors.map(reactorName)
        let you = String(localized: .chatMessageYou)
        names.removeAll { $0 == you }
        if mine { names.insert(you, at: 0) }
        return names.joined(separator: ", ")
    }

    private func chip(mine: Bool, unsealed: Bool, @ViewBuilder _ content: () -> some View) -> some View {
        HStack(spacing: SharedStyle.Space.x2) {
            content()
            if unsealed { ChatUnsealedLock() }
        }
        .padding(SharedStyle.Label.badge)
        .background(mine ? tint.opacity(0.14) : SharedStyle.Colors.Elements.inactive.opacity(0.08), in: Capsule())
        .contentShape(Capsule())
    }
}

// MARK: - Failed line

/// A send that did not get out, under the bubble: why, in libtacky's words or the reason's, and Retry beside it.
struct ChatFailedLine: View {
    let message: TackyMessage
    /// refused because we blocked them, and they still are
    var isBlocked = false
    /// refused because the group could not be encrypted, and it still cannot
    var isOpenRoom = false
    /// refused in a lobby that waits for the user's word: its menu has no "Send without encryption…"
    var isHeldByLobby = false
    let canRetry: Bool
    let onRetry: () -> Void
    var onUnblock: () -> Void = {}

    var body: some View {
        HStack(spacing: SharedStyle.Space.x6) {
            Text(isBlocked ? Self.blocked : Self.reason(message, isOpenRoom: isOpenRoom, isHeldByLobby: isHeldByLobby))
                .font(SharedStyle.Fonts.caption)
                .foregroundStyle(SharedStyle.Colors.Status.red)
                .multilineTextAlignment(.trailing)
            if isBlocked {
                pill(BlockQuestion.unblock, action: onUnblock)
                    .accessibilityIdentifier("chat.message.unblock")
            } else if canRetry {
                pill(String(localized: .chatMessageActionsRetry), action: onRetry)
                    .accessibilityIdentifier("chat.message.retry")
            }
        }
        .padding(.horizontal, SharedStyle.Space.x6)
    }

    private func pill(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(SharedStyle.Fonts.caption.weight(.semibold))
                .foregroundStyle(SharedStyle.Colors.Text.white)
                .padding(SharedStyle.Label.pill)
                .background(SharedStyle.Colors.Status.red, in: Capsule())
                .frame(minHeight: SharedStyle.Size.hitTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    static var blocked: String { String(localized: "Chat.message.failed.blocked", defaultValue: "Not sent: you blocked this contact") }

    /// why it failed, in words (message-row.ts `failReasonText`)
    static func reason(_ message: TackyMessage, isOpenRoom: Bool = false, isHeldByLobby: Bool = false) -> String {
        if message.isRefusedByOpenRoom, isOpenRoom || !message.isRefusedInClear {
            guard isOpenRoom else { return String(localized: "Chat.message.failed.encrypt", defaultValue: "Could not encrypt") }
            return isHeldByLobby || message.attachments.contains(where: \.isEncryptedShare)
                ? String(localized: "Chat.message.failed.roomHeld.file", defaultValue: "Not sent: this group can no longer be encrypted. Disable encryption and send it again")
                : String(localized: "Chat.message.failed.roomHeld", defaultValue: "Not sent: this group can no longer be encrypted. Hold to send without encryption")
        }
        // a room's private message from outside the room, a room that never said what it is: our words, not the error's
        if !message.error.isEmpty, !["not-in-room", "room_unknown"].contains(message.failReason), !message.isRefusedByBlock { return message.error }
        switch message.failReason {
        case "upload": return String(localized: "Chat.message.failed.upload", defaultValue: "Upload failed")
        case "otr": return String(localized: "SecretChat.failed.notEncrypted", defaultValue: "Not sent: the secret chat had ended")
        case "otr_fingerprint_changed": return String(localized: "SecretChat.failed.keyChanged", defaultValue: "Not sent: their key changed")
        case "encrypt": return String(localized: "Chat.message.failed.encrypt", defaultValue: "Could not encrypt")
        case "policy-violation": return String(localized: "Chat.message.failed.refused", defaultValue: "The server refused it")
        case "too-large": return String(localized: "Chat.message.failed.tooLarge", defaultValue: "Too long for your server")
        case "delivery": return String(localized: "Chat.message.failed.delivery", defaultValue: "Could not deliver")
        case "declined": return String(localized: "Chat.message.failed.declined", defaultValue: "Declined by the contact")
        case "not-in-room": return String(localized: "Chat.message.failed.notInRoom", defaultValue: "Not sent: you are not in this room")
        case "room_unknown": return String(localized: "Chat.message.failed.roomUnknown", defaultValue: "Not sent: the room did not say whether it is encrypted")
        default: return String(localized: "Chat.message.failed.notSent", defaultValue: "Not sent")
        }
    }
}

/// The open lock by a reaction that came in the clear on an encrypted message; not a warning's colour, honest ones have
/// it too.
struct ChatUnsealedLock: View {
    var body: some View {
        Image(systemName: "lock.open")
            .font(SharedStyle.Fonts.caption2)
            .foregroundStyle(SharedStyle.Colors.Text.sub)
            .accessibilityHidden(true)
    }
}
