import SwiftUI

/// The list's rows that nobody said, each a centred pill: a day, the line over what was unread, a notice
/// libtacky wrote into the chat, a day's messages this device cannot read.
struct ChatDayRow: View {
    let title: String

    var body: some View {
        KitPill(text: title, inRow: true)
            .frame(maxWidth: .infinity)
            .padding(.vertical, SharedStyle.Space.x8)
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
        .padding(.vertical, SharedStyle.Space.x8)
        .accessibilityElement(children: .combine)
    }

    private var rule: some View {
        Rectangle()
            .fill(SharedStyle.Colors.Elements.active.opacity(0.4))
            .frame(height: SharedStyle.Size.hairline / displayScale)
    }
}

/// A notice libtacky wrote into the chat (an OMEMO 0.3 session, a contact request and its answer), in its
/// own English words.
struct ChatNoticeRow: View {
    /// the notice's line, naming the other side as the chat does
    let text: String
    /// a pin's line goes to the message it names
    var onTap: (() -> Void)?

    var body: some View {
        Group {
            if let onTap {
                Button(action: onTap) { pill }
                    .buttonStyle(.plain)
                    .accessibilityHint(String(localized: "Chat.pins.goto", defaultValue: "Go to the pinned message"))
            } else {
                pill
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, SharedStyle.Space.x24)
        .padding(.vertical, SharedStyle.Space.x4)
    }

    private var pill: some View {
        KitPill(text: text, inRow: true)
            .lineLimit(4)
    }
}

/// A day's run of encrypted messages this device could not read, counted into one row; a tap says why.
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
        .padding(.vertical, SharedStyle.Space.x4)
        .accessibilityHint(String(localized: "Chat.unreadable.title", defaultValue: "Messages this device cannot read"))
        .sheet(isPresented: $isExplaining) {
            ChatUnreadableRunSheet(crypto: run.crypto)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
    }

    static func text(count: Int, crypto: Int) -> String {
        let what = String(localized: "Chat.unreadable.count", defaultValue: "\(count) encrypted messages can't be read on this device")
        guard crypto > 0 else { return what }
        return "\(what) \(String(localized: "Chat.unreadable.failed", defaultValue: "(\(crypto) could not be decrypted)"))"
    }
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
                    bullet(String(localized: "Chat.unreadable.helps.verify", defaultValue: "Verify this device from another device of yours, so your own messages are encrypted for it"))
                    bullet(String(localized: "Chat.unreadable.helps.trust", defaultValue: "Ask the contact to trust this device in their app"))
                    bullet(String(localized: "Chat.unreadable.helps.older", defaultValue: "Messages sent before this device was added stay unreadable here. Read them on a device that had them"))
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
