import Foundation

/// Join a group by its address or a link (the Join sheet's model side, anotherim-js
/// state/chat-actions.ts `joinRoom`). With no password the room is bookmarked and followed at once.
/// With one, the join waits for the group's answer: a room with channels redeems it as an invite
/// token by its native join; any other room is joined with what the link gave (`muc join_by_link`)
/// and bookmarked without it unless it is the room's own password (`RoomAddress.bookmarkPassword`).
@MainActor
enum RoomJoin {
    /// nil once joined, else the group's refusal in its words
    static func join(api: TackyAPI, muc2: Muc2Store, owner: BareJID, room: BareJID, nick: String, password: String) async -> String? {
        let chosenNick = nick.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !password.isEmpty else {
            await api.bookmarksJoin(owner.rawValue, jid: room.rawValue, nick: chosenNick, password: "")
            await follow(api: api, owner: owner, room: room, nick: chosenNick)
            return nil
        }
        if await muc2.isKnownRoom(owner, room: room.rawValue) {
            _ = await muc2.join(owner, room: room.rawValue, token: password, nick: chosenNick)
            return nil
        }
        do {
            try await api.mucJoinByLink(owner.rawValue, uri: RoomAddress.joinURI(room.rawValue, password: password), nick: chosenNick)
        } catch {
            return ErrorText.message(error)
        }
        let info = try? await api.mucRoomInfo(owner.rawValue, jid: room.rawValue)
        await api.bookmarksJoin(owner.rawValue, jid: room.rawValue, nick: chosenNick, password: RoomAddress.bookmarkPassword(password, info: info))
        await follow(api: api, owner: owner, room: room, nick: chosenNick)
        return nil
    }

    private static func follow(api: TackyAPI, owner: BareJID, room: BareJID, nick: String) async {
        await api.chatReopen(owner.rawValue, jid: RoomAddress.chat(room.rawValue))
        _ = await RoomService(api: api, account: owner.rawValue, room: room.rawValue).followAfterJoin(preferredNick: nick)
    }

    /// The password field is always there, a room we are not in saying nothing of its password until
    /// the join is refused: "Password" where the room or the link says it needs one, else optional.
    static func passwordPrompt(preview: TackyTypes.MucRoomInfo?, linkHasPassword: Bool) -> String {
        preview?.passwordProtected == true || linkHasPassword
            ? String(localized: "Rooms.join.password", defaultValue: "Password")
            : String(localized: "Rooms.new.password", defaultValue: "Password (optional)")
    }
}
