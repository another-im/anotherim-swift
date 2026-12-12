import SwiftUI

/// The open chat's pinned messages as a strip under the bar (style guide 4в21): the title over the shown pin's
/// words, a tap going to it and the next tap to the one pinned before, round and round; a cross that unpins it while
/// it is the only one, the list of them all in its place when there are more. In the bar's strip, whose height is
/// the list's top inset, so the reader keeps their place when it comes or goes.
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
            KitStrip {
                Button {
                    go(to: pin, row: row)
                } label: {
                    KitStripQuote(title: title(count: count), text: ChatPinsModel.preview(row))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("chat.pinnedBar")
                .accessibilityHint(String(localized: "Chat.pins.goto", defaultValue: "Go to the pinned message"))

                if count > 1 {
                    trailingButton("list.bullet", String(localized: "Chat.pins.all", defaultValue: "All pinned messages"), "chat.pinnedBar.list") {
                        showsList = true
                    }
                } else if !pins.isShared(pin) || pins.canShare() {
                    // one pin: the cross, where we may take it away; several: the list in its place
                    trailingButton("xmark", String(localized: "ChatsList.actions.unpin", defaultValue: "Unpin"), "chat.pinnedBar.unpin") {
                        asksUnpin = pin
                    }
                }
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

    private func trailingButton(_ systemImage: String, _ label: String, _ identifier: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(SharedStyle.Fonts.body)
                .foregroundStyle(SharedStyle.Colors.Text.sub)
                .frame(minWidth: SharedStyle.Size.hitTarget, minHeight: SharedStyle.Size.hitTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityIdentifier(identifier)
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

/// Every pinned message of the chat, from the pinned bar's list button (anotherim-js sheets/pinned-list.ts):
/// newest pinned first, each with its words and its time, and which kind it is where both are in the list;
/// a tap goes to it and closes the list, a swipe unpins it where we may
struct ChatPinnedList: View {
    @ObservedObject var pins: ChatPinsModel
    let window: [TackyMessageKey: TackyMessage]
    let onGoto: (Int64) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var asksUnpin: ChatPin?

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .kitSheetBar(String(localized: "Chat.pins.list", defaultValue: "Pinned messages"), close: { dismiss() })
            .background(SharedStyle.Colors.Background.light.ignoresSafeArea())
            .alert(
                ChatPinWords.unpinSharedQuestion(forEveryone: pins.sharedIsForEveryone),
                isPresented: Binding(get: { asksUnpin != nil }, set: { if !$0 { asksUnpin = nil } }),
                presenting: asksUnpin
            ) { asked in
                Button(String(localized: .globalCancel), role: .cancel) {}
                Button(String(localized: "ChatsList.actions.unpin", defaultValue: "Unpin"), role: .destructive) {
                    pins.unpinShared(asked)
                }
            }
    }

    @ViewBuilder
    private var content: some View {
        let list = pins.shown
        if list.isEmpty {
            ContentUnavailableView(String(localized: "Chat.pins.none", defaultValue: "No pinned messages"), systemImage: "pin")
        } else {
            List(list, id: \.id) { pin in
                row(pin)
            }
        }
    }

    /// both kinds in the list: each row says which it is
    private var mixed: Bool {
        !pins.shared.isEmpty && !pins.pins.isEmpty
    }

    private func row(_ pin: ChatPin) -> some View {
        let row = pins.row(for: pin, window: window)
        return Button {
            var stamp = pin.timestamp
            if stamp == 0, case .stored(let message) = row { stamp = message.timestamp }
            if stamp > 0 { onGoto(stamp) }
            dismiss()
        } label: {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: SharedStyle.Space.x2) {
                    if mixed {
                        Text(ChatPinWords.pinned(shared: pins.isShared(pin), forEveryone: pins.sharedIsForEveryone))
                            .font(SharedStyle.Fonts.caption)
                            .foregroundStyle(SharedStyle.Colors.Elements.active)
                    }
                    Text(ChatPinsModel.preview(row))
                        .foregroundStyle(SharedStyle.Colors.Text.main)
                        .lineLimit(2)
                }
                Spacer()
                if pin.timestamp > 0 {
                    Text(dateFromMicroseconds(pin.timestamp).formatted(date: .abbreviated, time: .shortened))
                        .font(SharedStyle.Fonts.caption)
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .swipeActions {
            // ours goes at once; a shared one where we may, asked first
            if !pins.isShared(pin) {
                Button(String(localized: "ChatsList.actions.unpin", defaultValue: "Unpin"), systemImage: "pin.slash", role: .destructive) {
                    pins.unpin(pin)
                }
            } else if pins.canShare() {
                Button(ChatPinWords.unpinShared(forEveryone: pins.sharedIsForEveryone), systemImage: "pin.slash") {
                    asksUnpin = pin
                }
            }
        }
        .task(id: pins.rowRead(pin, window: window)) {
            if pins.needsRow(pin, window: window) { await pins.loadRow(pin) }
        }
    }
}
