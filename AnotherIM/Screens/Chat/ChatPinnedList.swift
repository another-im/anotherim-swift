import SwiftUI

/// Every pinned message of the chat, from the pinned bar's list button (anotherim-js sheets/pinned-list.ts):
/// newest pinned first, each with its words and its time; a tap goes to it and closes the list,
/// a swipe unpins it
struct ChatPinnedList: View {
    @ObservedObject var pins: ChatPinsModel
    let window: [TackyMessageKey: TackyMessage]
    let onGoto: (Int64) -> Void

    @Environment(\.dismiss) private var dismiss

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

    private func row(_ pin: ChatPin) -> some View {
        let row = pins.row(for: pin, window: window)
        return Button {
            var stamp = pin.timestamp
            if stamp == 0, case .stored(let message) = row { stamp = message.timestamp }
            if stamp > 0 { onGoto(stamp) }
            dismiss()
        } label: {
            HStack(alignment: .firstTextBaseline) {
                Text(ChatPinsModel.preview(row))
                    .foregroundStyle(SharedStyle.Colors.Text.main)
                    .lineLimit(2)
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
            Button(String(localized: "ChatsList.actions.unpin", defaultValue: "Unpin"), systemImage: "pin.slash", role: .destructive) {
                pins.unpin(pin)
            }
        }
        .task(id: pins.rowRead(pin, window: window)) {
            if pins.needsRow(pin, window: window) { await pins.loadRow(pin) }
        }
    }
}
