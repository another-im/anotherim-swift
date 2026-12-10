import SwiftfulRouting
import SwiftUI

/// The forward window (anotherim-js chat-picker.ts, forward mode): "Forward to" with the cross at the leading
/// edge and a find field under the bar; the chats and the contacts (`ForwardTargets`), each with the round tick;
/// along the foot the button that says what happens ("Select chats", "Forward to <name>", "Send to N chats"), a
/// comment field over it for several. Forwarding something encrypted, a chat that would send it in the clear
/// says so under its name. One chat: the window goes and that chat opens with the forward over its composer;
/// several: the comment and the forwards go to each, in the list's order.
struct ChatForwardPicker: View {
    @Environment(\.router) private var router
    @Environment(\.sharedModal) private var modal
    @EnvironmentObject private var avatars: AvatarService

    let owner: BareJID
    let loadTargets: @MainActor () async -> [ForwardTarget]
    /// whether a chat sends encrypted (`omemo is_enabled`), nil when unknown; nil itself when nothing forwarded was
    var isEncrypted: (@MainActor (String) async -> Bool?)?
    /// the ticked chats in the list's order and the comment, called once the window is down
    let onForward: @MainActor ([ForwardTarget], String) -> Void

    @State private var rows: [ForwardTarget] = []
    @State private var picked: Set<String> = []
    @State private var query = ""
    @State private var comment = ""
    @State private var isLoading = true
    @State private var encrypted: [String: Bool] = [:]
    @State private var focusRequests = 0

    var body: some View {
        let shown = ForwardTargets.filter(rows, query: query)
        list(shown)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(SharedStyle.Colors.Background.light.ignoresSafeArea())
            .scrollDismissesKeyboard(.immediately)
            .safeAreaInset(edge: .bottom, spacing: 0) { foot }
            .kitBar(
                leading: { KitCloseButton(action: close).keyboardShortcut(.cancelAction) },
                title: { KitBarTitle(title: String(localized: "Chat.forward.title", defaultValue: "Forward to")) },
                strip: {
                    KitSearchField(prompt: String(localized: .globalSearch), text: $query, focusRequests: focusRequests)
                        .padding(.horizontal, SharedStyle.Space.x16)
                        .padding(.vertical, SharedStyle.Space.x6)
                }
            )
            // words typed are not thrown away by a stray swipe
            .interactiveDismissDisabled(!comment.isEmpty)
            .task {
                if SharedStyle.isMac { focusRequests += 1 }
                rows = await loadTargets()
                isLoading = false
            }
    }

    @ViewBuilder
    private func list(_ shown: [ForwardTarget]) -> some View {
        if isLoading {
            ProgressView()
        } else if shown.isEmpty {
            KitEmptyState(
                title: query.isEmpty
                    ? String(localized: "Chat.forward.none", defaultValue: "No other chats yet")
                    : String(localized: "Chat.forward.noMatch", defaultValue: "Nothing matches"),
                systemImage: query.isEmpty ? "bubble.left.and.bubble.right" : "magnifyingglass"
            )
        } else {
            KitList {
                section(String(localized: "Chat.forward.chats", defaultValue: "Chats"), shown.filter { $0.section == .chats })
                section(String(localized: "Chat.forward.contacts", defaultValue: "Contacts"), shown.filter { $0.section == .contacts })
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
        }
    }

    /// a heading only over rows, so a search that empties one leaves none
    @ViewBuilder
    private func section(_ title: String, _ rows: [ForwardTarget]) -> some View {
        if !rows.isEmpty {
            Section {
                ForEach(rows) { row in
                    KitPickRow(
                        title: row.name,
                        isPicked: picked.contains(row.jid),
                        onTap: { toggle(row) },
                        picture: { avatar(row) },
                        line: { line(row) }
                    )
                    .task(id: row.jid) {
                        guard let isEncrypted, encrypted[row.jid] == nil, let answer = await isEncrypted(row.jid) else { return }
                        encrypted[row.jid] = answer
                    }
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                    .alignmentGuide(.listRowSeparatorLeading) { _ in
                        SharedStyle.Space.x16 + SharedStyle.Fonts.element(SharedListRowIconSize.medium.size) + SharedStyle.Space.x12
                    }
                }
            } header: {
                KitSectionTitle(text: title)
            }
        }
    }

    /// a chat that would send the encrypted in the clear says so, after the open padlock
    @ViewBuilder private func line(_ row: ForwardTarget) -> some View {
        if encrypted[row.jid] == false {
            Label(String(localized: "Chat.forward.notEncrypted", defaultValue: "Not encrypted"), systemImage: "lock.open")
                .foregroundStyle(SharedStyle.Colors.Status.orange)
        } else {
            Text(row.isRoom ? String(localized: "Chat.forward.group", defaultValue: "Group") : ChatEntry.stripJoin(row.jid))
        }
    }

    @ViewBuilder private func avatar(_ row: ForwardTarget) -> some View {
        if let jid = try? BareJID(chat: row.jid) {
            KitAvatar(avatars: avatars, jid: jid, account: owner, size: .medium, name: row.isSelf ? nil : row.name, isRoom: row.isRoom)
        } else {
            KitGlyphAvatar(systemImage: "bubble.left")
        }
    }

    /// the comment for several chats over the button that says what happens
    private var foot: some View {
        let targets = ForwardTargets.picked(picked, in: rows)
        return VStack(spacing: SharedStyle.Space.x8) {
            if targets.count > 1 {
                TextField(String(localized: "Chat.forward.comment", defaultValue: "Add a comment"), text: $comment, axis: .vertical)
                    .font(SharedStyle.Fonts.composer)
                    .lineLimit(1 ... 4)
                    .submitLabel(.send)
                    .onSubmit { send(targets) }
                    .padding(.horizontal, SharedStyle.Space.x12)
                    .padding(.vertical, SharedStyle.Composer.fieldPadding)
                    .background(Color(.systemBackground), in: RoundedRectangle(cornerRadius: SharedStyle.Radius.field, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: SharedStyle.Radius.field, style: .continuous)
                            .strokeBorder(SharedStyle.Colors.Shape.separator, lineWidth: SharedStyle.Size.hairline)
                    }
            }
            Button(Self.actionTitle(targets)) { send(targets) }
                .buttonStyle(.kitPrimary)
                .disabled(targets.isEmpty)
                .keyboardShortcut(.defaultAction)
        }
        .padding(.horizontal, SharedStyle.Space.x16)
        .padding(.vertical, SharedStyle.Space.x12)
        .background(.bar)
        .overlay(alignment: .top) { KitBarRule() }
    }

    /// the button's words: what a press would do
    static func actionTitle(_ targets: [ForwardTarget]) -> String {
        switch targets.count {
        case 0: String(localized: "Chat.forward.select", defaultValue: "Select chats")
        case 1: String(localized: "Chat.forward.toOne", defaultValue: "Forward to \(targets[0].name)")
        default: String(localized: "Chat.forward.toMany", defaultValue: "Send to \(targets.count) chats")
        }
    }

    private func toggle(_ row: ForwardTarget) {
        if picked.contains(row.jid) { picked.remove(row.jid) } else { picked.insert(row.jid) }
    }

    private func close() {
        if let modal { modal.close(from: router) } else { router.dismissScreen() }
    }

    private func send(_ targets: [ForwardTarget]) {
        guard !targets.isEmpty else { return }
        let words = targets.count > 1 ? comment : ""
        router.leaveModal(modal) { [onForward] _ in
            onForward(targets, words)
        }
    }
}
