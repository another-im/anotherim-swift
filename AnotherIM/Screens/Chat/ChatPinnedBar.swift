import SwiftUI

/// The open chat's pinned messages as a bar under its header (anotherim-js
/// views/pinned-bar.ts): "Pinned message" -- "Pinned message 2 of 3" when
/// there are more -- over the shown pin's words, a tap going to it and the
/// next tap to the one pinned before, round and round; a cross that unpins
/// it while it is the only one, the list of them all in its place when there
/// are more. The account's own pins and those for both or for everyone.
/// Drawn in the page's top surface, whose measured height is the list's top
/// inset, so the reader keeps their place when the bar comes or goes.
struct ChatPinnedBar: View {
    @ObservedObject var pins: ChatPinsModel
    /// The pinned rows the chat's window holds, by key, for the shown pin's
    /// words (`ChatViewModel.pinnedRows`, kept with the rows' marks).
    let window: [TackyMessageKey: TackyMessage]
    /// Go to the message at this stamp (`ChatViewModel.goto(timestamp:)`).
    let onGoto: (Int64) -> Void

    /// the cross asks first: an unpin was too easy to make by mistake (anotherim-js pin-entries.ts `unpinEntry`)
    @State private var asksUnpin: ChatPin?
    @State private var showsList = false

    var body: some View {
        if let pin = pins.current {
            let count = pins.shown.count
            let row = pins.row(for: pin, window: window)
            HStack(spacing: SharedStyle.Space.x12) {
                Button {
                    go(to: pin, row: row)
                } label: {
                    label(count: count, row: row)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("chat.pinnedBar")
                .accessibilityHint(String(localized: "Chat.pins.goto", defaultValue: "Go to the pinned message"))

                if count > 1 {
                    Button {
                        showsList = true
                    } label: {
                        Image(systemName: "list.bullet")
                            .font(SharedStyle.Fonts.subheadline)
                            .foregroundStyle(SharedStyle.Colors.Text.sub)
                            .frame(width: 32, height: 32)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(String(localized: "Chat.pins.all", defaultValue: "All pinned messages"))
                    .accessibilityIdentifier("chat.pinnedBar.list")
                } else if !pins.isShared(pin) || pins.canShare() {
                    // one pin: the cross, where we may take it away; several: the list in its place
                    Button {
                        asksUnpin = pin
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
            }
            .padding(.leading, SharedStyle.Space.x16)
            .padding(.trailing, SharedStyle.Space.x8)
            .padding(.vertical, SharedStyle.Space.x6)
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
            .alert(
                unpinQuestion(asksUnpin),
                isPresented: Binding(get: { asksUnpin != nil }, set: { if !$0 { asksUnpin = nil } }),
                presenting: asksUnpin
            ) { asked in
                Button(String(localized: .globalCancel), role: .cancel) {}
                Button(String(localized: "ChatsList.actions.unpin", defaultValue: "Unpin"), role: .destructive) {
                    pins.unpinAny(asked)
                }
            }
            .sheet(isPresented: $showsList) {
                ChatPinnedList(pins: pins, window: window, onGoto: onGoto)
                    .presentationDetents([.medium, .large])
                    .presentationDragIndicator(.visible)
            }
        }
    }

    private func label(count: Int, row: ChatPinsModel.Row) -> some View {
        HStack(spacing: SharedStyle.Space.x8) {
            RoundedRectangle(cornerRadius: 1)
                .fill(SharedStyle.Colors.Elements.active)
                .frame(width: 2)
            Image(systemName: "pin.fill")
                .font(SharedStyle.Fonts.caption)
                .foregroundStyle(SharedStyle.Colors.Text.sub)
            VStack(alignment: .leading, spacing: SharedStyle.Space.x2) {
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

    /// a shared pin goes for the other side or the room too, and says so
    private func unpinQuestion(_ pin: ChatPin?) -> String {
        guard let pin, pins.isShared(pin) else {
            return String(localized: "Chat.pins.unpinQuestion", defaultValue: "Unpin this message?")
        }
        return ChatPinWords.unpinSharedQuestion(forEveryone: pins.sharedIsForEveryone)
    }

    private func title(count: Int) -> String {
        Self.title(count: count, position: count > 0 ? pins.cursor % count : 0)
    }

    /// the newest pin is the pinned message; of two the other is the previous one; of more each older one
    /// has its number, counted from the oldest
    static func title(count: Int, position: Int) -> String {
        if position == 0 { return String(localized: "Chat.pins.title", defaultValue: "Pinned message") }
        if count == 2 { return String(localized: "Chat.pins.previous", defaultValue: "Previous pinned message") }
        let number = count - position
        return String(localized: "Chat.pins.number", defaultValue: "Pinned message #\(number)")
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
