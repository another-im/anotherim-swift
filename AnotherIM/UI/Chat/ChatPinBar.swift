import SwiftUI

/// The pinned message's strip under the bar (style guide 4в21): the newest pin is "Pinned message", of two the
/// other "Previous pinned message", of more each older one "Pinned message #N" from the oldest. A tap goes to the
/// pin shown and the next tap to the one pinned before; one pin has the cross (asked first), more the list.
struct ChatPinStrip: View {
    @ObservedObject var pins: ChatPinsModel
    let window: [TackyMessageKey: TackyMessage]
    let onGoto: (Int64) -> Void

    @State private var asksUnpin: ChatPin?
    @State private var showsList = false

    var body: some View {
        if let pin = pins.current {
            let count = pins.shown.count
            let row = pins.row(for: pin, window: window)
            KitStrip(action: { go(to: pin, row: row) }, content: {
                Image(systemName: "pin.fill")
                    .font(SharedStyle.Fonts.caption)
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
                    .accessibilityHidden(true)
                KitStripQuote(title: ChatPinWords.title(count: count, position: pins.cursor % max(count, 1)), text: ChatPinsModel.preview(row))
                if count > 1 {
                    stripButton("list.bullet", label: String(localized: "Chat.pins.all", defaultValue: "All pinned messages")) {
                        showsList = true
                    }
                    .accessibilityIdentifier("chat.pinnedBar.list")
                } else if !pins.isShared(pin) || pins.canShare() {
                    stripButton("xmark", label: String(localized: "ChatsList.actions.unpin", defaultValue: "Unpin")) {
                        asksUnpin = pin
                    }
                    .accessibilityIdentifier("chat.pinnedBar.unpin")
                }
            })
            .accessibilityHint(String(localized: "Chat.pins.goto", defaultValue: "Go to the pinned message"))
            .accessibilityIdentifier("chat.pinnedBar")
            // again for the same pin when its kept row was dropped or the window let it go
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

    private func stripButton(_ systemImage: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(SharedStyle.Fonts.subheadline)
                .foregroundStyle(SharedStyle.Colors.Text.sub)
                .frame(minWidth: SharedStyle.Size.hitTarget, minHeight: SharedStyle.Size.hitTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    /// a shared pin goes for the other side or the room too, and says so
    private func unpinQuestion(_ pin: ChatPin?) -> String {
        guard let pin, pins.isShared(pin) else {
            return String(localized: "Chat.pins.unpinQuestion", defaultValue: "Unpin this message?")
        }
        return ChatPinWords.unpinSharedQuestion(forEveryone: pins.sharedIsForEveryone)
    }

    private func go(to pin: ChatPin, row: ChatPinsModel.Row) {
        if let stamp = ChatPinnedList.stamp(of: pin, row: row) { onGoto(stamp) }
        pins.advance()
    }
}

/// Every pinned message of the chat, from the strip's list button: newest pinned first, its words and time, and
/// which kind it is where both kinds are in the list; a tap goes to it and closes the list, a swipe unpins it
/// where we may (a shared one asked first).
struct ChatPinnedList: View {
    @ObservedObject var pins: ChatPinsModel
    let window: [TackyMessageKey: TackyMessage]
    let onGoto: (Int64) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var asksUnpin: ChatPin?

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(SharedStyle.Colors.Background.light.ignoresSafeArea())
            .kitSheetBar(String(localized: "Chat.pins.list", defaultValue: "Pinned messages"), close: { dismiss() })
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

    @ViewBuilder private var content: some View {
        let list = pins.shown
        if list.isEmpty {
            KitEmptyState(title: String(localized: "Chat.pins.none", defaultValue: "No pinned messages"), systemImage: "pin")
        } else {
            List(list, id: \.id) { pin in
                row(pin)
            }
            .listStyle(.plain)
        }
    }

    /// both kinds in the list: each row says which it is
    private var isMixed: Bool {
        !pins.shared.isEmpty && !pins.pins.isEmpty
    }

    private func row(_ pin: ChatPin) -> some View {
        let row = pins.row(for: pin, window: window)
        return Button {
            if let stamp = Self.stamp(of: pin, row: row) { onGoto(stamp) }
            dismiss()
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: SharedStyle.Space.x12) {
                VStack(alignment: .leading, spacing: SharedStyle.Space.x2) {
                    if isMixed {
                        Text(ChatPinWords.pinned(shared: pins.isShared(pin), forEveryone: pins.sharedIsForEveryone))
                            .font(SharedStyle.Fonts.caption)
                            .foregroundStyle(SharedStyle.Colors.Elements.active)
                    }
                    Text(ChatPinsModel.preview(row))
                        .font(SharedStyle.Fonts.body)
                        .foregroundStyle(SharedStyle.Colors.Text.main)
                        .lineLimit(2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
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

    /// where a pin's message stands: its own stamp, else its stored row's
    static func stamp(of pin: ChatPin, row: ChatPinsModel.Row) -> Int64? {
        var stamp = pin.timestamp
        if stamp == 0, case .stored(let message) = row { stamp = message.timestamp }
        return stamp > 0 ? stamp : nil
    }
}
