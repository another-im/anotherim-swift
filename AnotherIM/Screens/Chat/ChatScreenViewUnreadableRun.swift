import SwiftUI

/// A day's run of OMEMO messages this device could not read, as one line in
/// the history (libtacky's run row: `unreadable: run`, content `unreadable`).
///
/// A catch-up, a page back or a room's history used to bring each such
/// message as its own "[OMEMO] Message not encrypted for this device" bubble,
/// hundreds of them; libtacky counts them into one row per chat and day, and
/// this draws it as a pill like the day separator's, muted and with a lock,
/// so it reads as a fact about the chat rather than something said. A tap
/// opens the explanation (anotherim-js views/unreadable-row.ts).
struct ChatScreenRowViewUnreadableRun: View {
    let run: ChatUnreadableRunItem
    /// A centred line in the secondary ink and no pill (ChatPaneStyle.plainSystemRows).
    var plain = false

    @State private var isExplaining = false

    var body: some View {
        HStack {
            Spacer()

            Button {
                isExplaining = true
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "lock")
                        .font(.caption)
                    Text(ChatScreenRowViewUnreadableRun.text(count: run.count, crypto: run.crypto))
                        .multilineTextAlignment(.center)
                }
                .font(plain ? SharedStyle.Fonts.body3 : SharedStyle.Fonts.body3semibold)
                .foregroundStyle(plain ? SharedStyle.Colors.Text.sub : SharedStyle.Colors.Text.main.opacity(0.6))
                .padding(.vertical, 4)
                .padding(.horizontal, 10)
                .modifier(RunPill(isOn: !plain))
            }
            .buttonStyle(.plain)

            Spacer()
        }
        .padding(.vertical, 6)
        .sheet(isPresented: $isExplaining) {
            ChatUnreadableRunSheet(crypto: run.crypto)
                .presentationDetents([.medium, .large])
        }
    }

    /// The day separator's pill behind the line, where the layout draws one.
    private struct RunPill: ViewModifier {
        let isOn: Bool

        func body(content: Content) -> some View {
            if isOn {
                content.materialBackground(cornerRadius: SharedStyle.CornerRadius.big)
            } else {
                content
            }
        }
    }

    /// The pill's line: how many messages this device cannot read, and how
    /// many of them were for it but would not open.
    nonisolated static func text(count: Int, crypto: Int) -> String {
        let what = String(
            localized: "Chat.unreadable.count",
            defaultValue: "\(count) encrypted messages can't be read on this device"
        )
        guard crypto > 0 else { return what }
        let failed = String(
            localized: "Chat.unreadable.failed",
            defaultValue: "(\(crypto) could not be decrypted)"
        )
        return "\(what) \(failed)"
    }
}

/// Why the messages cannot be read, and what helps: the pill's sheet.
struct ChatUnreadableRunSheet: View {
    let crypto: Int

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text(String(
                        localized: "Chat.unreadable.why",
                        defaultValue: "These messages are end-to-end encrypted, but not for this device. Usually they were sent before this device was added to your account, or the sender's app does not trust this device yet."
                    ))

                    if crypto > 0 {
                        Text(String(
                            localized: "Chat.unreadable.crypto",
                            defaultValue: "\(crypto) messages were encrypted for this device but could not be decrypted. The connection repairs itself, and new messages should read again."
                        ))
                    }

                    Text(String(localized: "Chat.unreadable.helps", defaultValue: "What helps"))
                        .font(.headline)
                        .padding(.top, 4)

                    VStack(alignment: .leading, spacing: 8) {
                        bullet(String(
                            localized: "Chat.unreadable.helps.verify",
                            defaultValue: "Verify this device from another device of yours, so your own messages are encrypted for it."
                        ))
                        bullet(String(
                            localized: "Chat.unreadable.helps.trust",
                            defaultValue: "Ask the contact to trust this device in their app."
                        ))
                        bullet(String(
                            localized: "Chat.unreadable.helps.older",
                            defaultValue: "Messages sent before this device was added stay unreadable here; read them on a device that had them."
                        ))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
            }
            .navigationTitle(String(localized: "Chat.unreadable.title", defaultValue: "Messages this device cannot read"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(.globalOk) { dismiss() }
                }
            }
        }
    }

    private func bullet(_ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(verbatim: "•")
            Text(text)
        }
    }
}
