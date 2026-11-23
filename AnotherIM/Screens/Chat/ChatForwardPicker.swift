import SwiftfulRouting
import SwiftUI

// MARK: - Targets
/// One row of the forward picker.
struct ForwardTarget: Identifiable, Equatable, Sendable {
    enum Section: Sendable {
        /// Saved messages, then the conversations and the rooms.
        case chats
        /// The address book's people with no conversation yet.
        case contacts
    }

    let jid: String
    let name: String
    let isRoom: Bool
    let isSelf: Bool
    let section: Section

    var id: String { jid }
}

/// What the forward picker lists, after anotherim-js chat-picker.ts
/// `rows()` in its forward mode: under Chats the chat with ourselves first,
/// then the conversations and the rooms (left ones too) in the chat list's
/// order; under Contacts the people with no conversation yet, by name. The
/// chat the messages are in is left out, and so are a secret chat (it
/// carries words only and refuses a forward), a blocked contact and a
/// closed room.
enum ForwardTargets {
    static func rows(_ entries: [ChatEntry], owner: BareJID, source: String) -> [ForwardTarget] {
        let own = owner.rawValue
        let isSelf = { (entry: ChatEntry) in entry.selfChat || entry.jid.lowercased() == own }
        let usable = entries.filter { entry in
            !entry.jid.isEmpty && entry.jid != source && !entry.blocked && !["secret", "mtproto"].contains(entry.kind)
        }
        var out: [ForwardTarget] = []
        if source.lowercased() != own {
            let jid = usable.first(where: isSelf)?.jid ?? own
            out.append(ForwardTarget(jid: jid, name: String(localized: .chatsListSelfNotes), isRoom: false, isSelf: true, section: .chats))
        }
        let others = usable.filter { !isSelf($0) }
        let chats = others
            .filter { $0.isRoom ? !$0.closed : ChatsListViewModel.isListed($0) }
            .sorted(by: ChatsListViewModel.precedes)
        out += chats.map { target($0, section: .chats) }
        let listed = Set(chats.map(\.jid))
        out += others
            .filter { !$0.isRoom && !listed.contains($0.jid) }
            .map { target($0, section: .contacts) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        return out
    }

    /// The rows whose name or address holds the words, in their order.
    static func filter(_ rows: [ForwardTarget], query: String) -> [ForwardTarget] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !needle.isEmpty else { return rows }
        return rows.filter { $0.name.lowercased().contains(needle) || $0.jid.lowercased().contains(needle) }
    }

    /// Whether a forward of `messages` carries something encrypted, so a
    /// chat that sends in the clear is marked in the picker.
    static func carriesEncryption(_ messages: [TackyMessage]) -> Bool {
        messages.contains { !$0.retracted && $0.encryption == "omemo" }
    }

    /// The picked rows in the list's order, whatever order they were ticked in.
    static func picked(_ jids: Set<String>, in rows: [ForwardTarget]) -> [ForwardTarget] {
        rows.filter { jids.contains($0.jid) }
    }

    private static func target(_ entry: ChatEntry, section: ForwardTarget.Section) -> ForwardTarget {
        let name = entry.name.isEmpty ? ((try? BareJID(chat: entry.jid))?.localpart ?? entry.bareJID) : entry.name
        return ForwardTarget(jid: entry.jid, name: name, isRoom: entry.isRoom, isSelf: false, section: section)
    }
}

// MARK: - Pending forward
/// A forward to one chat, waiting over its composer for a comment
/// (anotherim-js state/forward.ts `PendingForward`, Telegram's way): the
/// bar names who wrote the messages and shows a line of them; Send sends
/// the field's words first, if any, then the forwards; the cross drops it.
struct ChatPendingForward: Equatable {
    /// The chat the messages are in, on the same account.
    let sourceChat: String
    /// Their stamps, oldest first.
    let timestamps: [Int64]
    /// Their row ids in the same order, what `message forward` names them by
    /// (`-timestamp` left the methods in libtacky 1.3).
    let ids: [String]
    /// Who wrote them, one name or several joined.
    let author: String
    /// One message's words; "3 messages" for several.
    let body: String
    /// The first message's files, for the bar's picture.
    let attachments: [TackyAttachment]

    /// `messages` from `sourceChat`, named by `author` (the chat's own
    /// naming of a row's sender).
    init?(_ messages: [TackyMessage], sourceChat: String, author: (TackyMessage) -> String) {
        let kept = messages.filter { !$0.retracted }.sorted { $0.timestamp < $1.timestamp }
        guard let first = kept.first else { return nil }
        self.sourceChat = sourceChat
        timestamps = kept.map(\.timestamp)
        ids = kept.map(\.rowID)
        var names: [String] = []
        for message in kept {
            let name = author(message)
            if !name.isEmpty, !names.contains(name) { names.append(name) }
        }
        self.author = names.joined(separator: ", ")
        body = kept.count == 1
            ? first.body
            : String(localized: "Chat.forward.count", defaultValue: "\(kept.count) messages")
        attachments = kept.first(where: { !$0.attachments.isEmpty })?.attachments ?? []
    }
}

// MARK: - Picker
/// The forward window (anotherim-js chat-picker.ts, forward mode): "Forward
/// to" with the cross before it, a find field, the chats and contacts
/// (`ForwardTargets`) each with a round tick at its right, and along the
/// bottom the button that says what will happen -- "Select chats" while
/// none is ticked, "Forward to <name>" for one, "Send to N chats" for
/// several, with a comment field over it then. Forwarding something that
/// came encrypted, a chat that would send it in the clear says so under its
/// name, with the open padlock the chat's header shows (`isEncrypted`, asked
/// as each row appears). One chat: the modal goes,
/// that chat opens with the forward over its composer for a comment
/// (`ChatPendingForward`). Several: the comment and the forwards go to each
/// in the list's order, and the modal goes.
struct ChatForwardPicker: View {
    @Environment(\.router) private var router
    @Environment(\.sharedModal) private var modal
    @EnvironmentObject private var avatars: AvatarService

    let owner: BareJID
    let loadTargets: @MainActor () async -> [ForwardTarget]
    /// Whether a chat sends encrypted (`omemo is_enabled`), nil when unknown;
    /// nil itself when what is forwarded was not encrypted.
    var isEncrypted: (@MainActor (String) async -> Bool?)?
    /// The ticked chats in the list's order and the comment, called once the modal is down.
    let onForward: @MainActor ([ForwardTarget], String) -> Void

    @State private var rows: [ForwardTarget] = []
    @State private var picked: Set<String> = []
    @State private var query = ""
    @State private var comment = ""
    @State private var isLoading = true
    @State private var encrypted: [String: Bool] = [:]

    var body: some View {
        let shown = ForwardTargets.filter(rows, query: query)
        list(shown)
            .background(SharedStyle.Colors.Background.light)
            .scrollDismissesKeyboard(.immediately)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                actionBar
            }
            .sharedPageBar(
                title: String(localized: "Chat.forward.title", defaultValue: "Forward to"),
                search: SharedPageSearch(
                    text: $query,
                    prompt: String(localized: .globalSearch),
                    focusesOnAppear: true
                )
            )
            // Words typed are not thrown away by a stray swipe (sheet.ts's `#typed`).
            .interactiveDismissDisabled(!comment.isEmpty)
            .task {
                rows = await loadTargets()
                isLoading = false
            }
    }

    @ViewBuilder
    private func list(_ shown: [ForwardTarget]) -> some View {
        if isLoading {
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if shown.isEmpty {
            Text(query.isEmpty
                ? String(localized: "Chat.forward.none", defaultValue: "No other chats yet")
                : String(localized: "Chat.forward.noMatch", defaultValue: "Nothing matches"))
                .font(SharedStyle.Fonts.subheadline)
                .foregroundStyle(SharedStyle.Colors.Text.sub)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            List {
                section(String(localized: "Chat.forward.chats", defaultValue: "Chats"), shown.filter { $0.section == .chats })
                section(String(localized: "Chat.forward.contacts", defaultValue: "Contacts"), shown.filter { $0.section == .contacts })
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
        }
    }

    /// A strip only over rows, so a search that empties one leaves no heading.
    @ViewBuilder
    private func section(_ title: String, _ rows: [ForwardTarget]) -> some View {
        if !rows.isEmpty {
            SharedSection {
                ForEach(rows) { row in
                    ForwardTargetRow(
                        target: row,
                        owner: owner,
                        avatars: avatars,
                        isPicked: picked.contains(row.jid),
                        inTheClear: encrypted[row.jid] == false
                    ) {
                        if picked.contains(row.jid) { picked.remove(row.jid) } else { picked.insert(row.jid) }
                    }
                    .task(id: row.jid) {
                        guard let isEncrypted, encrypted[row.jid] == nil,
                              let answer = await isEncrypted(row.jid)
                        else { return }
                        encrypted[row.jid] = answer
                    }
                    .listRowInsets(EdgeInsets(top: SharedStyle.Space.x6, leading: SharedStyle.Space.x16, bottom: SharedStyle.Space.x6, trailing: SharedStyle.Space.x16))
                    .listRowBackground(Color.clear)
                }
            } header: {
                Text(title)
                    .font(SharedStyle.Fonts.subheadline.weight(.semibold))
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
            }
        }
    }

    /// The comment for several chats over the button that says what happens.
    private var actionBar: some View {
        let targets = ForwardTargets.picked(picked, in: rows)
        return VStack(spacing: SharedStyle.Space.x8) {
            if targets.count > 1 {
                TextField(String(localized: "Chat.forward.comment", defaultValue: "Add a comment"), text: $comment)
                    .font(SharedStyle.Fonts.callout)
                    .submitLabel(.send)
                    .onSubmit { send(targets) }
                    .padding(.horizontal, SharedStyle.Space.x12)
                    .frame(minHeight: 40)
                    .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: SharedStyle.CornerRadius.default, style: .continuous))
            }
            Button {
                send(targets)
            } label: {
                Text(Self.actionTitle(targets))
                    .font(SharedStyle.Fonts.callout.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.roundedRectangle(radius: SharedStyle.CornerRadius.default))
            .tint(SharedStyle.Colors.Elements.active)
            .disabled(targets.isEmpty)
            .keyboardShortcut(.defaultAction)
        }
        .padding(.horizontal, SharedStyle.Space.x16)
        .padding(.vertical, SharedStyle.Space.x12)
        .background {
            SharedStyle.Colors.Background.light.ignoresSafeArea(edges: .bottom)
        }
        .overlay(alignment: .top) {
            Rectangle()
                .fill(SharedStyle.Colors.Shape.separator)
                .frame(height: 1)
        }
    }

    /// The button's words: what a press would do.
    static func actionTitle(_ targets: [ForwardTarget]) -> String {
        switch targets.count {
        case 0: String(localized: "Chat.forward.select", defaultValue: "Select chats")
        case 1: String(localized: "Chat.forward.toOne", defaultValue: "Forward to \(targets[0].name)")
        default: String(localized: "Chat.forward.toMany", defaultValue: "Send to \(targets.count) chats")
        }
    }

    private func send(_ targets: [ForwardTarget]) {
        guard !targets.isEmpty else { return }
        let words = targets.count > 1 ? comment : ""
        router.leaveModal(modal) { [onForward] _ in
            onForward(targets, words)
        }
    }
}

/// A row: the picture, the name and under it the address (or "Group"), and
/// the round tick at its right, filled in the accent once ticked. A chat
/// that would send an encrypted message in the clear says "Not encrypted"
/// there instead, in the warning, after the open padlock.
private struct ForwardTargetRow: View {
    let target: ForwardTarget
    let owner: BareJID
    let avatars: AvatarService
    let isPicked: Bool
    let inTheClear: Bool
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: SharedStyle.Space.x12) {
                avatar
                VStack(alignment: .leading, spacing: SharedStyle.Space.x2) {
                    Text(target.name)
                        .font(SharedStyle.Fonts.callout.weight(.semibold))
                        .foregroundStyle(SharedStyle.Colors.Text.main)
                        .lineLimit(1)
                    if inTheClear {
                        Label(String(localized: "Chat.forward.notEncrypted", defaultValue: "Not encrypted"), systemImage: "lock.open")
                            .font(SharedStyle.Fonts.caption)
                            .foregroundStyle(SharedStyle.Colors.Status.orange)
                            .lineLimit(1)
                    } else {
                        Text(subtitle)
                            .font(SharedStyle.Fonts.caption)
                            .foregroundStyle(SharedStyle.Colors.Text.sub)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: isPicked ? "checkmark.circle.fill" : "circle")
                    .font(SharedStyle.Fonts.glyph)
                    .foregroundStyle(isPicked ? SharedStyle.Colors.Elements.active : SharedStyle.Colors.Elements.inactive)
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .hoverEffect(.highlight)
        .accessibilityAddTraits(isPicked ? .isSelected : [])
    }

    @ViewBuilder private var avatar: some View {
        if let jid = try? BareJID(chat: target.jid) {
            PeerAvatarView(avatars: avatars, jid: jid, account: owner, iconSize: .medium, letterSource: target.isSelf ? nil : target.name)
        } else {
            SharedAvatarView(iconType: .none, iconSize: .medium)
        }
    }

    private var subtitle: String {
        if target.isRoom { return String(localized: "Chat.forward.group", defaultValue: "Group") }
        return ChatEntry.stripJoin(target.jid)
    }
}
