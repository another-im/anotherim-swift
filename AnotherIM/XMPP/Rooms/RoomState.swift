/// What a room's details draw about it, read when they open
/// (`RoomService.load`, GROUPCHATS-SPEC.md §2).
struct RoomState: Equatable, Sendable {
    /// The room's bare JID.
    let room: String
    /// Our account's bare JID.
    let account: String

    var me = RoomSelf()
    var info: TackyTypes.MucRoomInfo?
    var subject = ""
    /// Present occupants by nick.
    var occupants: [String: TackyTypes.Occupant] = [:]

    init(room: String, account: String) {
        self.room = RoomAddress.room(room)
        self.account = account.lowercased()
    }

    var abilities: RoomAbilities {
        RoomAbilities(me: me, info: info)
    }
}
