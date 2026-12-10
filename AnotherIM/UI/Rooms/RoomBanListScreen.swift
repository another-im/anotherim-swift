import SwiftfulRouting
import SwiftUI

/// The ban list, for admins: who is banned and why, and Lift.
struct RoomBanListScreen: View {
    @Environment(\.router) private var router
    @EnvironmentObject private var env: AppEnvironment
    @ObservedObject var room: RoomViewModel

    var body: some View {
        KitList {
            if let list = room.state.outcasts {
                if list.isEmpty {
                    Text(String(localized: "Rooms.banned.none", defaultValue: "Nobody is banned"))
                        .font(SharedStyle.Fonts.subheadline)
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                        .frame(maxWidth: .infinity)
                        .listRowBackground(Color.clear)
                } else {
                    Section {
                        ForEach(list) { item in
                            RoomPersonRow(
                                room: room,
                                jid: item.jid,
                                title: item.jid,
                                subtitle: item.reason.isEmpty ? nil : "“\(item.reason)”"
                            ) {
                                Button(String(localized: "Rooms.banned.lift", defaultValue: "Lift")) {
                                    Task { await room.unban(item.jid) }
                                }
                                .font(SharedStyle.Fonts.body)
                                .buttonStyle(.borderless)
                                .frame(minHeight: SharedStyle.Size.hitTarget)
                            }
                        }
                    }
                }
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
            }
        }
        .listStyle(.insetGrouped)
        .tint(SharedStyle.Colors.Elements.active)
        .kitPageChrome(String(localized: "Rooms.banned", defaultValue: "Banned"), subtitle: countLine)
        // listening while up: a lift is shown by its affiliation change, and the group's page under this one has
        // stopped listening on leaving
        .task {
            await room.start()
            await room.loadOutcasts()
        }
        .onDisappear { room.stop() }
        .onChange(of: room.lastError) { _, error in
            guard let error else { return }
            router.showStatusToast(.warning(title: error))
            room.lastError = nil
        }
    }

    /// how many are banned, under the title
    private var countLine: String? {
        guard let count = room.state.outcasts?.count, count > 0 else { return nil }
        return String(localized: "Rooms.banned.count", defaultValue: "\(count) people")
    }
}

/// A person in one of a group's lists: the avatar, a name, a second line, and what can be done at the row's end.
struct RoomPersonRow<Trailing: View>: View {
    @EnvironmentObject private var env: AppEnvironment
    let room: RoomViewModel
    let jid: String
    let title: String
    let subtitle: String?
    @ViewBuilder let trailing: () -> Trailing

    var body: some View {
        KitRow(
            title: title,
            subtitle: subtitle,
            leading: {
                if let address = try? BareJID(jid) {
                    KitAvatar(avatars: env.avatars, jid: address, account: room.owner, size: .small, name: title)
                        .accessibilityHidden(true)
                }
            },
            trailing: trailing
        )
    }
}
