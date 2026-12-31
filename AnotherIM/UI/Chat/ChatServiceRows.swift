import SwiftUI

/// The list's rows that nobody said, each a centred pill on a plain wash (nothing to redraw while the list
/// scrolls): a day, a notice libtacky wrote into the chat, a day's messages this device cannot read; and the line
/// over what was unread.
struct ChatDayRow: View {
    let title: String

    init(separator: ChatDaySeparatorItem) {
        title = separator.title
    }

    var body: some View {
        KitPill(text: title, inRow: true)
            .frame(maxWidth: .infinity)
            .padding(.bottom, SharedStyle.Bubble.rowGap())
            .accessibilityAddTraits(.isHeader)
    }
}

/// The line over the first unread message: a rule across the row, the words on it.
struct ChatNewMessagesRow: View {
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        HStack(spacing: SharedStyle.Space.x8) {
            rule
            Text(String(localized: "Chat.newMessages", defaultValue: "New messages"))
                .font(SharedStyle.Fonts.footnote.weight(.semibold))
                .foregroundStyle(SharedStyle.Colors.Elements.active)
                .layoutPriority(1)
            rule
        }
        .padding(.horizontal, SharedStyle.Space.x16)
        .padding(.bottom, SharedStyle.Bubble.rowGap())
        .accessibilityElement(children: .combine)
    }

    private var rule: some View {
        Rectangle()
            .fill(SharedStyle.Colors.Elements.active.opacity(0.4))
            .frame(height: SharedStyle.Size.hairline / displayScale)
    }
}

/// A notice libtacky wrote into the chat (`ChatNoticeItem`): a fact about the chat rather than something said, never
/// a bubble. A pin's line goes to the message it names.
struct ChatNoticeRow: View {
    let notice: ChatNoticeItem
    /// who a notice names when it names the other side: the contact, or the room
    var peerName = ""
    var onTap: (() -> Void)?

    var body: some View {
        Group {
            if let onTap {
                Button(action: onTap) { pill }
                    .buttonStyle(.plain)
            } else {
                pill
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, SharedStyle.Space.x24)
        .padding(.bottom, SharedStyle.Bubble.rowGap())
    }

    private var pill: some View {
        KitPill(text: notice.text(peerName: peerName), inRow: true)
            .lineLimit(4)
    }
}

/// A day's run of encrypted messages this device could not read, counted into one row by libtacky (`unreadable:
/// run`); a tap says why and what helps.
struct ChatUnreadableRunRow: View {
    let run: ChatUnreadableRunItem

    @State private var isExplaining = false

    var body: some View {
        Button {
            isExplaining = true
        } label: {
            KitPill(text: Self.text(count: run.count, crypto: run.crypto), systemImage: "lock", inRow: true)
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, SharedStyle.Space.x24)
        .padding(.bottom, SharedStyle.Bubble.rowGap())
        .accessibilityHint(String(localized: "Chat.unreadable.title", defaultValue: "Messages this device cannot read"))
        .sharedSheet(isPresented: $isExplaining) {
            ChatUnreadableRunSheet(crypto: run.crypto)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
    }

    /// how many messages this device cannot read, and how many of them were for it but would not open
    static func text(count: Int, crypto: Int) -> String {
        let what = String(localized: "Chat.unreadable.count", defaultValue: "\(count) encrypted messages can't be read on this device")
        guard crypto > 0 else { return what }
        return "\(what) \(String(localized: "Chat.unreadable.failed", defaultValue: "(\(crypto) could not be decrypted)"))"
    }
}

/// over the top row when a page back brought only messages this device cannot read, counted into a run further
/// down or into one above the rows drawn
struct ChatUnreadableAboveRow: View {
    var body: some View {
        KitPill(text: Self.text, systemImage: "lock", inRow: true)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, SharedStyle.Space.x24)
            .padding(.bottom, SharedStyle.Bubble.rowGap())
    }

    static let text = String(localized: "Chat.unreadable.above", defaultValue: "Older messages here are encrypted and can't be read on this device")
}

/// Why the messages cannot be read and what helps, under the modal sheet's bar with the cross at the left.
struct ChatUnreadableRunSheet: View {
    let crypto: Int

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: SharedStyle.Space.x12) {
                Text(String(
                    localized: "Chat.unreadable.why",
                    defaultValue: "These messages are end-to-end encrypted, but not for this device: they were sent before it was added, or the sender’s app does not trust it yet"
                ))
                if crypto > 0 {
                    Text(String(
                        localized: "Chat.unreadable.crypto",
                        defaultValue: "\(crypto) messages were encrypted for this device but could not be decrypted. The connection repairs itself, and new messages should read again."
                    ))
                }
                Text(String(localized: "Chat.unreadable.helps", defaultValue: "What helps"))
                    .font(SharedStyle.Fonts.headline)
                    .padding(.top, SharedStyle.Space.x4)
                VStack(alignment: .leading, spacing: SharedStyle.Space.x8) {
                    bullet(String(
                        localized: "Chat.unreadable.helps.verify",
                        defaultValue: "Verify this device from another device of yours, so your own messages are encrypted for it"
                    ))
                    bullet(String(localized: "Chat.unreadable.helps.trust", defaultValue: "Ask the contact to trust this device in their app"))
                    bullet(String(
                        localized: "Chat.unreadable.helps.older",
                        defaultValue: "Messages sent before this device was added stay unreadable here. Read them on a device that had them"
                    ))
                }
            }
            .font(SharedStyle.Fonts.body)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(SharedStyle.Space.x16)
        }
        .kitSheetBar(String(localized: "Chat.unreadable.title", defaultValue: "Messages this device cannot read"), close: { dismiss() })
    }

    private func bullet(_ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: SharedStyle.Space.x8) {
            Text(verbatim: "•")
            Text(text)
        }
    }
}
