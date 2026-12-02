import SwiftUI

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
            .sharedTopBar(
                leads: false,
                centred: true,
                onSheet: true,
                leading: {
                    SharedTopBarButton(image: Image(systemName: "xmark"), action: { dismiss() })
                        .keyboardShortcut(.cancelAction)
                        .accessibilityLabel(String(localized: "Main.info.close", defaultValue: "Close"))
                },
                identity: {
                    SharedTopBarTitle(title: String(localized: "Chat.pins.list", defaultValue: "Pinned messages"), subtitle: nil, centred: true)
                }
            )
            .sharedTopBarOverWindow()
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
