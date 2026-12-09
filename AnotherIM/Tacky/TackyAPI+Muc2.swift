import Foundation

// MUC2 rooms (HANDBOOK §muc2, libtacky 1.3.0-beta5) and their voice channels
// (HANDBOOK §muc2voice, since 1.3.0-beta6), with the groupcall verbs a voice
// channel adds (set_mute, set_screen_share, watch_stream) and the library's
// version line. The calls anotherim-js makes from `state/muc2.ts` and
// `state/muc2-voice.ts`, frame for frame. A room's chat is the muc module's:
// its channels are joined through the bookmarks as any room.
//
// Written blind on 2026-11-23 (TACKY-MIGRATION.md §10): nothing here has
// been compiled.

extension TackyAPI {
    // MARK: - Services and rooms

    /// The MUC2 services the account's server lists.
    func muc2Services(_ acc: String) async throws -> [TackyTypes.MuxService] {
        try await backend.call(TackyWire.Mux.services(acc: acc))
    }

    /// A service's public rooms.
    func muc2Rooms(_ acc: String, service: String) async throws -> [TackyTypes.MuxRoomItem] {
        try await backend.call(TackyWire.Mux.rooms(acc: acc, service: service))
    }

    /// A room's (or a channel's) facts and our standing there.
    func muc2Room(_ acc: String, jid: String) async throws -> TackyTypes.MuxRoom {
        try await backend.call(TackyWire.Mux.room(acc: acc, jid: jid))
    }

    /// A room's channels (the space node's items), in no promised order:
    /// `Muc2Rules.channelOrder` sorts them.
    func muc2Channels(_ acc: String, room: String) async throws -> [TackyTypes.MuxChannel] {
        try await backend.call(TackyWire.Mux.channels(acc: acc, room: room))
    }

    /// Our permissions in a room or a channel.
    func muc2Permissions(_ acc: String, jid: String) async throws -> TackyTypes.MuxPermissions {
        try await backend.call(TackyWire.Mux.permissions(acc: acc, jid: jid))
    }

    /// Make a room; answers its JID and the channels made with it.
    func muc2Create(
        _ acc: String, service: String, name: String, slug: String? = nil, description: String? = nil,
        isPublic: Bool, joinModel: String, template: String
    ) async throws -> TackyTypes.MuxCreated {
        try await backend.call(TackyWire.Mux.create(
            acc: acc, name: name, service: service,
            description: description.flatMap { $0.isEmpty ? nil : $0 },
            joinModel: joinModel, public: isPublic,
            slug: slug.flatMap { $0.isEmpty ? nil : $0 }, template: template
        ))
    }

    /// The native join (a token from a link, or none for an open room or a
    /// knock); a knock room may refuse with `<JoinRefused>` naming
    /// `approval-required` before this throws.
    func muc2Join(_ acc: String, room: String, token: String? = nil, nick: String? = nil) async throws -> TackyTypes.MuxJoined {
        try await backend.call(TackyWire.Mux.join(
            acc: acc, room: room,
            nick: nick.flatMap { $0.isEmpty ? nil : $0 },
            token: token.flatMap { $0.isEmpty ? nil : $0 }
        ))
    }

    /// Leave the room: the membership ends, and every channel's with it.
    func muc2Leave(_ acc: String, room: String) async throws {
        _ = try await backend.request(TackyWire.Mux.leave(acc: acc, room: room))
    }

    /// Destroy the room and all its channels (owners).
    func muc2Destroy(_ acc: String, room: String, reason: String? = nil) async throws {
        _ = try await backend.request(TackyWire.Mux.destroy(acc: acc, room: room, reason: reason.flatMap { $0.isEmpty ? nil : $0 }))
    }

    /// Change the room's name, description, listing, join model or guests.
    func muc2UpdateRoom(
        _ acc: String, room: String, name: String? = nil, description: String? = nil,
        isPublic: Bool? = nil, joinModel: String? = nil, guests: Bool? = nil
    ) async throws {
        _ = try await backend.request(TackyWire.Mux.updateRoom(
            acc: acc, room: room, description: description, guests: guests, joinModel: joinModel, name: name, public: isPublic
        ))
    }

    /// The room's rules of default notifications, with the list's version.
    func muc2DefaultRules(_ acc: String, room: String) async throws -> TackyTypes.MuxDefaultSubscriptions {
        try await backend.call(TackyWire.Mux.defaultSubscriptions(acc: acc, room: room))
    }

    /// Replace the room's rules; answers the new list. A stale version is refused.
    func muc2SetDefaultRules(
        _ acc: String, room: String, rules: [TackyTypes.MuxDefaultRule], version: String
    ) async throws -> TackyTypes.MuxDefaultSubscriptions {
        try await backend.call(TackyWire.Mux.setDefaultSubscriptions(acc: acc, room: room, rules: rules, version: version.isEmpty ? nil : version))
    }

    /// Make a channel (`kind` text, voice or feed); answers the room and the channel made.
    func muc2CreateChannel(
        _ acc: String, room: String, slug: String, name: String, kind: String, category: String? = nil
    ) async throws -> TackyTypes.MuxCreated {
        try await backend.call(TackyWire.Mux.createChannel(
            acc: acc, room: room, slug: slug, category: category.flatMap { $0.isEmpty ? nil : $0 }, kind: kind, name: name
        ))
    }

    func muc2DeleteChannel(_ acc: String, jid: String) async throws {
        _ = try await backend.request(TackyWire.Mux.deleteChannel(acc: acc, jid: jid))
    }

    /// Our room-wide nick.
    func muc2SetNick(_ acc: String, room: String, nick: String) async throws {
        _ = try await backend.request(TackyWire.Mux.setNick(acc: acc, nick: nick, room: room))
    }

    // MARK: - Invites

    /// Make an invite link (`expire` seconds and `uses`, 0 for the service's most).
    func muc2Invite(
        _ acc: String, room: String, channel: String? = nil, expire: Int = 0, uses: Int = 0, admin: Bool = false, label: String = ""
    ) async throws -> TackyTypes.MuxInvite {
        try await backend.call(TackyWire.Mux.invite(
            acc: acc, room: room, channel: channel.flatMap { $0.isEmpty ? nil : $0 },
            expire: expire > 0 ? expire : nil, grant: admin ? "admin" : nil,
            label: label.isEmpty ? nil : label, uses: uses > 0 ? uses : nil
        ))
    }

    /// The room's invites we may see (ours; an admin's: all), without their tokens.
    func muc2Invites(_ acc: String, room: String) async throws -> [TackyTypes.MuxInvite] {
        try await backend.call(TackyWire.Mux.invites(acc: acc, room: room))
    }

    func muc2RevokeInvite(_ acc: String, room: String, id: String) async throws {
        _ = try await backend.call(TackyWire.Mux.revokeInvite(acc: acc, room: room, id: id))
    }

    /// The card a link opens, before joining; throws with the room's words (an expired link, say).
    func muc2Preview(_ acc: String, room: String, token: String) async throws -> TackyTypes.MuxPreview {
        try await backend.call(TackyWire.Mux.preview(acc: acc, room: room, token: token))
    }

    // MARK: - Voice channels (muc2voice)

    /// A voice channel's #info form.
    func muc2VoiceChannel(_ acc: String, jid: String) async throws -> TackyTypes.MuxVoiceInfo {
        try await backend.call(TackyWire.Muxvoice.channel(acc: acc, jid: jid))
    }

    /// Follow a voice channel's occupancy without joining; answers who is in
    /// it now, groupcall `<State>` rows of kind `muc2voice` after.
    func muc2VoiceWatch(_ acc: String, jid: String) async throws -> [TackyTypes.GroupcallVoice] {
        try await backend.call(TackyWire.Muxvoice.watch(acc: acc, jid: jid))
    }

    func muc2VoiceUnwatch(_ acc: String, jid: String) async throws {
        _ = try await backend.request(TackyWire.Muxvoice.unwatch(acc: acc, jid: jid))
    }

    /// Hear nobody, or hear them again.
    func muc2VoiceSetDeafen(_ acc: String, jid: String, on: Bool) async throws {
        _ = try await backend.request(TackyWire.Muxvoice.setDeafen(acc: acc, enabled: on, jid: jid))
    }

    /// Raise or lower our hand on a stage channel.
    func muc2VoiceSetHand(_ acc: String, jid: String, raised: Bool) async throws {
        _ = try await backend.request(TackyWire.Muxvoice.setHand(acc: acc, jid: jid, raised: raised))
    }

    /// A moderator's action on a participant: `server_mute` (with `media`
    /// camera or screen, else the microphone), `server_deaf`, `disconnect`,
    /// `move` (`to` another voice channel of the room) or `speaker`.
    func muc2VoiceModerate(
        _ acc: String, jid: String, occupantID: String, action: String,
        value: Bool? = nil, media: String? = nil, to: String? = nil
    ) async throws {
        _ = try await backend.request(TackyWire.Muxvoice.moderate(
            acc: acc, action: action, jid: jid, occupantId: occupantID, media: media, to: to, value: value
        ))
    }

    // MARK: - groupcall verbs since 1.3

    /// Our microphone in a MatrixRTC or voice channel call, as others see it.
    func groupcallSetMute(_ acc: String, room: String, muted: Bool) async throws {
        _ = try await backend.request(TackyWire.Groupcall.setMute(acc: acc, enabled: muted, jid: room))
    }

    /// Share our screen, or stop; the capture is the host's (HANDBOOK §groupcall set_screen_share).
    func groupcallSetScreenShare(_ acc: String, room: String, on: Bool) async throws {
        _ = try await backend.request(TackyWire.Groupcall.setScreenShare(acc: acc, enabled: on, jid: room))
    }

    /// Watch another member's shared screen in a voice channel's call, or
    /// stop: named by their occupant id (the `<State>` row's), which wins
    /// over a nick two members may share. `<StreamWatch>` says when it plays.
    func groupcallWatchStream(_ acc: String, room: String, occupantID: String, on: Bool) async throws {
        _ = try await backend.request(TackyWire.Groupcall.watchStream(acc: acc, enabled: on, jid: room, occupantId: occupantID))
    }

    // MARK: - The library

    /// `library version`: the version and the commit the backend was built
    /// from, for "libtacky version: <version> (<hash>)".
    func libraryVersion() async throws -> TackyTypes.LibraryVersion {
        try await backend.call(TackyWire.Library.version())
    }
}

// MARK: - What of a channel reaches us (mux-0 §8.2)

extension TackyAPI {
    /// Our subscriptions in a room, each with its origin: our own choice or the room's default.
    func muc2Subscriptions(_ acc: String, room: String) async throws -> [TackyTypes.MuxSubscription] {
        try await backend.call(TackyWire.Mux.subscriptions(acc: acc, room: room))
    }

    /// `level`: all, mentions, none, or default (back to the room's rules); answers the room's subscriptions after it.
    func muc2SetSubscription(_ acc: String, room: String, channel: String, level: String) async throws -> [TackyTypes.MuxSubscription] {
        try await backend.call(TackyWire.Mux.setSubscription(acc: acc, channel: channel, level: level, room: room))
    }
}

// MARK: - Who may see and write in a channel (mux-perm-0 §6)

extension TackyAPI {
    func muc2Overwrites(_ acc: String, channel: String) async throws -> TackyTypes.MuxOverwrites {
        try await backend.call(TackyWire.Mux.overwrites(acc: acc, channel: channel))
    }

    /// Replace the named entries; one with allow and deny both empty removes it. Answers the new set.
    func muc2SetOverwrites(
        _ acc: String, channel: String, overwrites: [TackyTypes.MuxOverwrite], version: String
    ) async throws -> TackyTypes.MuxOverwrites {
        try await backend.call(TackyWire.Mux.setOverwrites(acc: acc, channel: channel, overwrites: overwrites, version: version))
    }

    /// The room's hats with their positions and permissions.
    func muc2Hats(_ acc: String, room: String) async throws -> [TackyTypes.MuxHat] {
        try await backend.call(TackyWire.Mux.hats(acc: acc, room: room))
    }
}
