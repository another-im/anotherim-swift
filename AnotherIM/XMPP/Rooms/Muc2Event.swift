import Foundation

/// One `muc2` or `muc2voice` event (HANDBOOK §muc2, §muc2voice; libtacky
/// 1.3): a MUC2 room's facts, channels or permissions changed, our join
/// went in or was refused, we left, or a moderator moved us to another
/// voice channel. Rooms are bare and lowercased, as `RoomAddress.room`
/// gives them. The call of a voice channel is groupcall's (`GroupCallEvent`).
enum Muc2Event: Equatable, Sendable {
    /// `<RoomChanged>`: read the room again; `gone` once it was destroyed.
    case roomChanged(room: String, gone: Bool)
    /// `<ChannelsChanged>`: channels published anew or retracted.
    case channelsChanged(room: String, changed: [String], removed: [String])
    /// `<PermissionsChanged>`: what we hold in the room (`channel` the room
    /// for the lobby) changed.
    case permissionsChanged(room: String, channel: String, allow: [String], version: String, until: Int64)
    /// `<Joined>`: the native join went in (ours, or a knock approved).
    case joined(room: String, nick: String, occupantID: String)
    /// `<Left>`: our membership ended.
    case left(room: String)
    /// `<JoinRefused>`: told before the join's error, so the join can tell a
    /// knock filed (`registration-required` with `approval-required`) from a refusal.
    case joinRefused(room: String, condition: String, app: String, text: String)
    /// `muc2voice <Moved>`: a moderator moved us out of `channel`, to `to`
    /// ("" when it is no channel we follow).
    case voiceMoved(channel: String, to: String)

    static func from(_ event: TackyEvent) -> Muc2Event? {
        let bare = { (jid: String?) in RoomAddress.room(jid ?? "") }
        switch (event.module, event.name) {
        case ("muc2", "RoomChanged"):
            guard let args = event.decode(TackyTypes.Muc2RoomChangedEvent.self) else { return nil }
            return .roomChanged(room: bare(args.room), gone: args.gone ?? false)

        case ("muc2", "ChannelsChanged"):
            guard let args = event.decode(TackyTypes.Muc2ChannelsChangedEvent.self) else { return nil }
            return .channelsChanged(room: bare(args.room), changed: (args.changed ?? []).map(bare), removed: (args.removed ?? []).map(bare))

        case ("muc2", "PermissionsChanged"):
            guard let args = event.decode(TackyTypes.Muc2PermissionsChangedEvent.self) else { return nil }
            let room = bare(args.room)
            let channel = bare(args.channel)
            return .permissionsChanged(
                room: room, channel: channel.isEmpty ? room : channel,
                allow: args.allow ?? [], version: args.version ?? "", until: args.until ?? 0
            )

        case ("muc2", "Joined"):
            guard let args = event.decode(TackyTypes.Muc2JoinedEvent.self) else { return nil }
            return .joined(room: bare(args.room), nick: args.nick ?? "", occupantID: args.occupantId ?? "")

        case ("muc2", "Left"):
            guard let args = event.decode(TackyTypes.Muc2LeftEvent.self) else { return nil }
            return .left(room: bare(args.room))

        case ("muc2", "JoinRefused"):
            guard let args = event.decode(TackyTypes.Muc2JoinRefusedEvent.self) else { return nil }
            return .joinRefused(room: bare(args.room), condition: args.condition, app: args.app ?? "", text: args.text ?? "")

        case ("muc2voice", "Moved"):
            guard let args = event.decode(TackyTypes.Muc2voiceMovedEvent.self) else { return nil }
            return .voiceMoved(channel: bare(args.jid), to: bare(args.to))

        default:
            return nil
        }
    }

    /// The room or channel the event names.
    var room: String {
        switch self {
        case .roomChanged(let room, _), .channelsChanged(let room, _, _), .permissionsChanged(let room, _, _, _, _),
            .joined(let room, _, _), .left(let room), .joinRefused(let room, _, _, _):
            return room

        case .voiceMoved(let channel, _):
            return channel
        }
    }
}
