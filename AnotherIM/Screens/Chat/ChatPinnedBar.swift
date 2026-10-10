import SwiftUI

/// The open chat's pinned messages, as a bar under its header, anotherim-js's
/// pinned-bar.ts: the newest pin's words under "Pinned message" -- "Pinned
/// message 2 of 3" when there are more -- a tap going to it and the next
/// tap to the one pinned before, and a cross that unpins the one shown. A
/// pin made on another device for a message this one has not stored yet is
/// counted but not shown. Pins are this account's own: the peer sees nothing.
struct ChatPinnedBar: View {
    let pins: [TackyTypes.PinnedMessage]
    let messages: [TackyMessage]
    let onGo: (Int64) -> Void
    let onUnpin: (Int64) -> Void

    @State private var at = 0

    /// Whether there is a pin stored here to show.
    nonisolated static func shows(_ pins: [TackyTypes.PinnedMessage]) -> Bool {
        pins.contains { $0.timestamp > 0 }
    }

    var body: some View {
        // Newest pin first; those not stored here are counted, not shown.
        let shown = pins.reversed().filter { $0.timestamp > 0 }
        if !shown.isEmpty {
            let index = at % shown.count
            let pin = shown[index]
            HStack(spacing: SharedStyle.Spacing.medium) {
                Button {
                    onGo(pin.timestamp)
                    at = (index + 1) % shown.count
                } label: {
                    HStack(spacing: SharedStyle.Spacing.medium) {
                        Rectangle()
                            .fill(SharedStyle.Colors.Elements.active)
                            .frame(width: 2)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(label(index: index))
                                .font(SharedStyle.Fonts.body4)
                                .foregroundStyle(SharedStyle.Colors.Elements.active)
                            Text(words(for: pin))
                                .font(SharedStyle.Fonts.body3)
                                .foregroundStyle(SharedStyle.Colors.Text.main)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint(String(localized: "Chat.pins.go", defaultValue: "Go to the pinned message"))

                Button {
                    onUnpin(pin.timestamp)
                } label: {
                    Image(systemName: "xmark")
                        .font(SharedStyle.Fonts.body3)
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "Chat.message.actions.unpin", defaultValue: "Unpin"))
            }
            .padding(.horizontal, SharedStyle.Padding.default)
            .padding(.vertical, SharedStyle.Spacing.medium)
            .background(.ultraThinMaterial)
            .overlay(alignment: .bottom) {
                Rectangle()
                    .fill(SharedStyle.Colors.Shape.separator)
                    .frame(height: 1)
            }
            .onChange(of: pins.count) { _, _ in at = 0 }
        }
    }

    private func label(index: Int) -> String {
        pins.count > 1
            ? String(localized: "Chat.pins.nOfCount", defaultValue: "Pinned message \(index + 1) of \(pins.count)")
            : String(localized: "Chat.pins.one", defaultValue: "Pinned message")
    }

    private func words(for pin: TackyTypes.PinnedMessage) -> String {
        guard let row = messages.first(where: { $0.timestamp == pin.timestamp }) else {
            return String(localized: "Chat.pins.furtherUp", defaultValue: "A message further up")
        }
        if !row.body.isEmpty { return row.body.split(whereSeparator: \.isNewline).joined(separator: " ") }
        let preview = ChatMessagePreview.attachmentPreview(row.attachments)
        return preview.isEmpty ? String(localized: "Chat.pins.attachment", defaultValue: "Attachment") : preview
    }
}
