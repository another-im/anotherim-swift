import SwiftUI

// The room model as the app runs it: its dependencies from `AppEnvironment`,
// the call model as its audio session, and the nick colours as SwiftUI's.

extension RoomEnvironment {
    @MainActor
    static func app(_ appEnv: AppEnvironment) -> RoomEnvironment {
        RoomEnvironment(
            api: { try? appEnv.api() },
            runtime: { try? appEnv.xmppRuntime() },
            audio: { appEnv.calls },
            log: { operation, owner, room, error in
                appEnv.logChatError(operation: operation, owner: owner, dialog: room, error: error)
            },
            destroyedRooms: { appEnv.destroyedRooms },
            blocked: { appEnv.blockedJIDs[$0] }
        )
    }
}

extension RoomViewModel {
    convenience init(appEnv: AppEnvironment, owner: BareJID, room: BareJID, entry: ChatEntry? = nil) {
        self.init(environment: .app(appEnv), owner: owner, room: room, entry: entry)
    }
}

extension CallsModel: GroupCallAudio {}  // `hasLiveOneToOneCall`

extension RoomAuthorsModel {
    /// The nick's XEP-0392 colour, once `color batch` answered.
    func color(forNick nick: String) -> Color? {
        colors[nick].flatMap(Color.init(hexString:))
    }
}

extension Color {
    /// `#rrggbb` (or `rrggbb`) as a colour; `nil` for anything else.
    init?(hexString: String) {
        guard let rgb = RoomAuthorsModel.rgb(hex: hexString) else { return nil }
        self.init(red: rgb.red, green: rgb.green, blue: rgb.blue)
    }
}
