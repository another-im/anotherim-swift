import AnotherComponents
import AnotherDesign
import AnotherModels
import ConversationCore
import SwiftUI

/// What the screen does that the cell asks for: forward (the shell picks
/// the chats), show a message's info, open the emoji picker, show a picture
/// or video (the shell's viewer; Quick Look without one), a room member's
/// card (by nick) or a chat with them alone (by address), `@nick` in the composer.
struct MessageActions {
    var forward: (MessageItem) -> Void = { _ in }
    var openMedia: ((MessageItem, Int) -> Void)?
    var info: (MessageItem) -> Void = { _ in }
    var moreReactions: (MessageItem) -> Void = { _ in }
    var openMember: (String) -> Void = { _ in }
    var messagePrivately: (String) -> Void = { _ in }
    /// A shared contact's card: its address and the name its sender gave.
    var addContact: (String, String) -> Void = { _, _ in }
    var mention: (String) -> Void = { _ in }
}

extension EnvironmentValues {
    @Entry var messageActions = MessageActions()
}

/// A message's row with what one does to it: the menu (six reactions and
/// more, then reply, forward, copy, edit, a room author's mention, private
/// chat and card, retry, delete, select, info), the same as VoiceOver's
/// actions, a swipe to the right to reply (iOS), a tap in selection mode.
struct MessageCell: View {
    let row: MessageRow
    @Environment(ConversationModel.self) private var model
    @Environment(\.messageActions) private var actions
    @State private var drag: CGFloat = 0
    @State private var replied = false
    @State private var confirmingDelete = false
    @State private var confirmingDeleteForMe = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let quickReactions = ["👍", "❤️", "😂", "😮", "😢", "🙏"]

    private var message: MessageItem { row.message }

    var body: some View {
        let selecting = model.selection != nil
        MessageRowView(
            row: row,
            highlighted: model.window.highlight == message.key,
            selecting: selecting,
            selected: model.selection?.contains(message.key) ?? false,
            onReplyDrag: dragged,
            onReplyEnd: released
        ) {
            if selecting {
                Button { model.toggleSelected(message) } label: {
                    model.selection?.contains(message.key) == true ? Text("Deselect", bundle: .module) : Text("Select", bundle: .module)
                }
            } else {
                actionButtons
            }
        }
        .offset(x: drag)
        .overlay(alignment: .leading) {
            if drag > 0 {
                Image(systemName: "arrowshape.turn.up.left.fill")
                    .foregroundStyle(.secondary)
                    .opacity(Double(min(drag / 60, 1)))
                    .padding(.leading, Space.small)
            }
        }
        .onTapGesture {
            if selecting { model.toggleSelected(message) }
        }
        .contextMenu {
            if !selecting { menu }
        }
        #if os(iOS)
        .sensoryFeedback(.impact(weight: .light), trigger: replied)
        #endif
        .confirmationDialog(Text("Delete for everyone?", bundle: .module), isPresented: $confirmingDelete, titleVisibility: .visible) {
            Button(role: .destructive) { Task { await model.retract(message) } } label: { Text("Delete", bundle: .module) }
        } message: {
            Text("The message is removed for everyone in the chat. Clients that do not support it keep it.", bundle: .module)
        }
        .confirmationDialog(Text("Delete for you?", bundle: .module), isPresented: $confirmingDeleteForMe, titleVisibility: .visible) {
            Button(role: .destructive) { Task { await model.deleteForMe([message]) } } label: { Text("Delete", bundle: .module) }
        } message: {
            Text("The message is removed from this device only. The others in the chat keep it.", bundle: .module)
        }
    }

    /// To the right, past 60 points: reply, with a tick of the haptics (iOS).
    private func dragged(_ width: CGFloat) {
        guard model.selection == nil, model.canReply(message) else { return }
        drag = min(width, 90)
        if drag > 60, !replied { replied = true }
    }

    private func released() {
        if replied { model.reply(to: message) }
        replied = false
        withAnimation(reduceMotion ? nil : .spring(duration: 0.25)) { drag = 0 }
    }

    @ViewBuilder
    private var menu: some View {
        if model.canReact(message) {
            ControlGroup {
                ForEach(Self.quickReactions, id: \.self) { emoji in
                    Button { Task { await model.react(emoji, to: message) } } label: { Text(verbatim: emoji) }
                }
            }
            .controlGroupStyle(.palette)
        }
        actionButtons
    }

    /// The menu's actions after the reactions: VoiceOver's actions too.
    @ViewBuilder
    private var actionButtons: some View {
        if model.canReact(message) {
            Button { actions.moreReactions(message) } label: { Label { Text("More reactions…", bundle: .module) } icon: { Image(systemName: "face.smiling") } }
        }
        if model.canReply(message) {
            Button { model.reply(to: message) } label: { Label { Text("Reply", bundle: .module) } icon: { Image(systemName: "arrowshape.turn.up.left") } }
        }
        if model.canForward(message) {
            Button { actions.forward(message) } label: { Label { Text("Forward", bundle: .module) } icon: { Image(systemName: "arrowshape.turn.up.right") } }
        }
        if model.canCopy(message) {
            Button { Platform.copy(message.body) } label: { Label { Text("Copy", bundle: .module) } icon: { Image(systemName: "doc.on.doc") } }
        }
        if model.canEdit(message) {
            Button { model.startEditing(message) } label: { Label { Text("Edit", bundle: .module) } icon: { Image(systemName: "pencil") } }
        }
        if model.header.isRoom, !message.sender.isMe, !message.sender.name.isEmpty {
            let nick = message.sender.name
            if model.header.lock == nil {
                Button { actions.mention(nick) } label: { Label { Text("Mention", bundle: .module) } icon: { Image(systemName: "at") } }
            }
            if let address = model.privateAddress(of: message) {
                Button { actions.messagePrivately(address) } label: { Label { Text("Message privately", bundle: .module) } icon: { Image(systemName: "bubble.left") } }
            }
            Button { actions.openMember(nick) } label: { Label { Text("About \(nick)", bundle: .module) } icon: { Image(systemName: "person.crop.circle") } }
        }
        if model.canResend(message) {
            Button { Task { await model.resend(message) } } label: { Label { Text("Retry", bundle: .module) } icon: { Image(systemName: "arrow.clockwise") } }
        }
        if model.canSendPlaintext(message) {
            Button { Task { await model.sendPlaintext(message) } } label: { Label { Text("Send without encryption", bundle: .module) } icon: { Image(systemName: "lock.open") } }
        }
        if model.canPin(message) {
            if model.isPinned(message.key) {
                Button { Task { await model.setPinned(message.key, false) } } label: { Label { Text("Unpin", bundle: .module) } icon: { Image(systemName: "pin.slash") } }
            } else {
                Button { Task { await model.setPinned(message.key, true) } } label: { Label { Text("Pin", bundle: .module) } icon: { Image(systemName: "pin") } }
            }
        }
        if model.canPinForEveryone(message) {
            if model.isPinnedForEveryone(message.key) {
                Button { Task { await model.setPinnedForEveryone(message.rowID, false) } } label: { Label { Text("Unpin for Everyone", bundle: .module) } icon: { Image(systemName: "pin.slash") } }
            } else {
                Button { Task { await model.setPinnedForEveryone(message.rowID, true) } } label: { Label { Text("Pin for Everyone", bundle: .module) } icon: { Image(systemName: "pin.circle") } }
            }
        }
        Button { model.selection = [message.key] } label: { Label { Text("Select", bundle: .module) } icon: { Image(systemName: "checkmark.circle") } }
        Button { actions.info(message) } label: { Label { Text("Info", bundle: .module) } icon: { Image(systemName: "info.circle") } }
        if model.canDeleteForMe(message) || model.canRetract(message) { Divider() }
        if model.canDeleteForMe(message) {
            Button(role: .destructive) { confirmingDeleteForMe = true } label: { Label { Text("Delete for Me…", bundle: .module) } icon: { Image(systemName: "trash") } }
        }
        if model.canRetract(message) {
            Button(role: .destructive) { confirmingDelete = true } label: { Label { Text("Delete for everyone…", bundle: .module) } icon: { Image(systemName: "trash") } }
        }
    }
}

/// Every reaction there is room for: the emoji grid behind "More reactions".
struct EmojiPicker: View {
    let onPick: (String) -> Void
    @Environment(\.dismiss) private var dismiss

    private static let groups: [(String, String)] = [
        ("Smileys", "😀😃😄😁😆😅🤣😂🙂🙃😉😊😇🥰😍🤩😘😗😚😙😋😛😜🤪😝🤑🤗🤭🤫🤔🤐🤨😐😑😶😏😒🙄😬🤥😌😔😪🤤😴😷🤒🤕🤢🤮🥵🥶🥴😵🤯🤠🥳😎🤓🧐😕😟🙁😮😯😲😳🥺😦😧😨😰😥😢😭😱😖😣😞😓😩😫🥱😤😡😠🤬😈👿💀💩🤡👻👽🤖"),
        ("Gestures", "👋🤚🖐✋🖖👌🤌🤏✌️🤞🤟🤘🤙👈👉👆👇☝️👍👎✊👊🤛🤜👏🙌👐🤲🤝🙏💪"),
        ("Hearts", "❤️🧡💛💚💙💜🖤🤍🤎💔❣️💕💞💓💗💖💘💝"),
        ("Things", "🔥✨⭐️🌟💯✅❌❓❗️💤🎉🎊🎁🏆⚽️🏔️⛰️🌧️☀️🌈☕️🍺🍕🎂📌📎✏️📷🎵🚀")
    ]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.regular) {
                    ForEach(Self.groups, id: \.0) { name, emoji in
                        Text(LocalizedStringKey(name), bundle: .module).font(.headline)
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 40))], spacing: Space.small) {
                            ForEach(emoji.map(String.init), id: \.self) { item in
                                Button {
                                    onPick(item)
                                    dismiss()
                                } label: {
                                    Text(verbatim: item).font(.largeTitle)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
                .padding()
            }
            .navigationTitle(Text("Reactions", bundle: .module))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { CloseButton(fallback: Text("Cancel", bundle: .module)) { dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

/// A message's info: when, how it went, who read it (a room), its earlier forms.
struct MessageInfoView: View {
    let message: MessageItem
    @Environment(ConversationModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var revisions: [Revision] = []
    @State private var readers: [String] = []

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent { Text(message.date, format: .dateTime) } label: { Text("Sent", bundle: .module) }
                    if let delivery = message.delivery {
                        LabeledContent { DeliveryTicks(delivery) } label: { Text("Status", bundle: .module) }
                    }
                    if let reason = message.failReason {
                        LabeledContent { Text(verbatim: reason) } label: { Text("Not sent", bundle: .module) }
                    }
                    LabeledContent {
                        Text(message.encryption == .omemo ? "OMEMO" : "None", bundle: .module)
                    } label: {
                        Text("Encryption", bundle: .module)
                    }
                }
                if model.header.isRoom, !readers.isEmpty {
                    Section {
                        ForEach(readers, id: \.self) { Text(verbatim: $0) }
                    } header: {
                        Text("Read by", bundle: .module)
                    }
                }
                if !revisions.isEmpty {
                    Section {
                        ForEach(revisions, id: \.date) { revision in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(verbatim: revision.body)
                                Text(revision.date, format: .dateTime).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    } header: {
                        Text("Edit history", bundle: .module)
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle(Text("Message", bundle: .module))
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { CloseButton(fallback: Text("Done", bundle: .module)) { dismiss() } }
            }
            .task {
                if message.edited || message.hasHistory { revisions = await model.revisions(of: message) }
                if model.header.isRoom, message.sender.isMe { readers = await model.readers(of: message) }
            }
        }
        #if os(macOS)
        .frame(minWidth: 380, minHeight: 320)
        #endif
    }
}
