import SwiftUI

/// The open chat's pinned messages as a bar under its header (anotherim-js
/// views/pinned-bar.ts): "Pinned message" -- "Pinned message 2 of 3" when
/// there are more -- over the shown pin's words, a tap going to it and the
/// next tap to the one pinned before, round and round, and a cross that
/// unpins the one shown. Pins are this account's own: the peer sees nothing.
/// Drawn in the page's top surface, whose measured height is the list's top
/// inset, so the reader keeps their place when the bar comes or goes.
struct ChatPinnedBar: View {
    @ObservedObject var pins: ChatPinsModel
    /// The pinned rows the chat's window holds, by key, for the shown pin's
    /// words (`ChatViewModel.pinnedRows`, kept with the rows' marks).
    let window: [TackyMessageKey: TackyMessage]
    /// Go to the message at this stamp (`ChatViewModel.goto(timestamp:)`).
    let onGoto: (Int64) -> Void

    var body: some View {
        if let pin = pins.current {
            let count = pins.shown.count
            let row = pins.row(for: pin, window: window)
            HStack(spacing: SharedStyle.Spacing.default) {
                Button {
                    go(to: pin, row: row)
                } label: {
                    label(count: count, row: row)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("chat.pinnedBar")
                .accessibilityHint(String(localized: "Chat.pins.goto", defaultValue: "Go to the pinned message"))

                Button {
                    pins.unpin(pin)
                } label: {
                    Image(systemName: "xmark")
                        .font(SharedStyle.Fonts.subheadline)
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                        .frame(width: 32, height: 32)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "ChatsList.actions.unpin", defaultValue: "Unpin"))
                .accessibilityIdentifier("chat.pinnedBar.unpin")
            }
            .padding(.leading, SharedStyle.Padding.default)
            .padding(.trailing, SharedStyle.Padding.small)
            .padding(.vertical, SharedStyle.Spacing.medium)
            .background(.bar)
            .overlay(alignment: .bottom) {
                Rectangle()
                    .fill(SharedStyle.Colors.Shape.separator)
                    .frame(height: 0.5)
            }
            // Again for the same pin when its kept row was dropped (moved,
            // the history cleared) or the window let it go.
            .task(id: pins.rowRead(pin, window: window)) {
                if pins.needsRow(pin, window: window) { await pins.loadRow(pin) }
            }
        }
    }

    private func label(count: Int, row: ChatPinsModel.Row) -> some View {
        HStack(spacing: SharedStyle.Spacing.halfBig) {
            RoundedRectangle(cornerRadius: 1)
                .fill(SharedStyle.Colors.Elements.active)
                .frame(width: 2)
            Image(systemName: "pin.fill")
                .font(SharedStyle.Fonts.caption)
                .foregroundStyle(SharedStyle.Colors.Text.sub)
            VStack(alignment: .leading, spacing: 1) {
                Text(title(count: count))
                    .font(SharedStyle.Fonts.caption.weight(.semibold))
                    .foregroundStyle(SharedStyle.Colors.Elements.active)
                Text(ChatPinsModel.preview(row))
                    .font(SharedStyle.Fonts.subheadline)
                    .foregroundStyle(SharedStyle.Colors.Text.main)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .fixedSize(horizontal: false, vertical: true)
        .contentShape(Rectangle())
    }

    private func title(count: Int) -> String {
        guard count > 1 else { return String(localized: "Chat.pins.title", defaultValue: "Pinned message") }
        let number = pins.cursor % count + 1
        return String(localized: "Chat.pins.titleOf", defaultValue: "Pinned message \(number) of \(count)")
    }

    /// To the pin shown, and the next tap to the one pinned before it. A pin
    /// whose stamp the store has not answered is found in the window by its id.
    private func go(to pin: TackyTypes.PinnedMessage, row: ChatPinsModel.Row) {
        var stamp = pin.timestamp
        if stamp == 0, case .stored(let message) = row { stamp = message.timestamp }
        if stamp > 0 { onGoto(stamp) }
        pins.advance()
    }
}

/// The small pin in a pinned message's meta row, beside its time.
struct ChatPinGlyph: View {
    let color: Color

    var body: some View {
        Image(systemName: "pin.fill")
            .font(SharedStyle.Fonts.caption2)
            .foregroundStyle(color)
            .accessibilityLabel(String(localized: "Chat.pins.pinned", defaultValue: "Pinned"))
    }
}
