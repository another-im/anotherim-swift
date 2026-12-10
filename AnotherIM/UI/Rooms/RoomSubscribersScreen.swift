import SwiftfulRouting
import SwiftUI

/// Who follows the room on MUC/Sub (ejabberd), for admins.
struct RoomSubscribersScreen: View {
    @ObservedObject var room: RoomViewModel

    var body: some View {
        KitList {
            if let subscribers = room.subscribers {
                ForEach(subscribers, id: \.jid) { subscriber in
                    RoomPersonRow(
                        room: room,
                        jid: subscriber.jid,
                        title: subscriber.nick.isEmpty ? subscriber.jid : subscriber.nick,
                        subtitle: subscriber.nick.isEmpty ? nil : subscriber.jid
                    ) { EmptyView() }
                }
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
            }
        }
        .listStyle(.insetGrouped)
        .kitPageChrome(String(localized: "Rooms.subscribers", defaultValue: "Subscribers"))
        .task { await room.loadSubscribers() }
    }
}
