import Foundation

// MLS in MUC2 text channels (HANDBOOK §mls `channel_*`, libtacky
// 1.3.0-beta7; the round's MLS-API.md): a channel whose `requires` names
// https://ns.another.im/mls/1 has no XEP-0045 face -- its chat is
// `channel?join` as any room's, filled by libtacky's `mls` module, never
// joined through a bookmark. Joining its group is `channel_join` (libtacky
// retries the service's `conflict` itself); `<ChannelStatus>` says how
// it stands (MlsChannelEvent).
//
// Written blind on 2026-11-23 (TACKY-MIGRATION.md §11): nothing here has
// been compiled for iOS.

extension TackyAPI {
    /// Whether this build carries MLS (every libtacky build since 1.3.0-beta7).
    func mlsAvailable(_ acc: String) async throws -> Bool {
        try await backend.call(TackyWire.Mls.available(acc: acc))
    }

    /// This device into the channel's MLS group (an external commit after
    /// the whole tree is checked); the outcome comes as `<ChannelStatus>`.
    func mlsChannelJoin(_ acc: String, channel: String) async throws {
        _ = try await backend.request(TackyWire.Mls.channelJoin(acc: acc, jid: channel))
    }

    /// This device out of the channel's group (a SelfRemove).
    func mlsChannelLeave(_ acc: String, channel: String) async throws {
        _ = try await backend.request(TackyWire.Mls.channelLeave(acc: acc, jid: channel))
    }

    /// Where the channel stands with MLS.
    func mlsChannelStatus(_ acc: String, channel: String) async throws -> TackyTypes.MlsChannelStatus {
        try await backend.call(TackyWire.Mls.channelStatus(acc: acc, jid: channel))
    }

    /// Every device of the channel's group, ours included, with `vouched`.
    func mlsChannelMembers(_ acc: String, channel: String) async throws -> [TackyTypes.MlsChannelDevice] {
        try await backend.call(TackyWire.Mls.channelMembers(acc: acc, jid: channel))
    }

    /// An owner turns MLS on (or off) for an existing channel.
    func mlsChannelEnable(_ acc: String, channel: String, on: Bool) async throws {
        _ = try await backend.request(TackyWire.Mls.channelEnable(acc: acc, jid: channel, on: on))
    }

    /// Ask the channel's service to remove a device (`unvouched`, `gone`, or none).
    func mlsChannelRemove(_ acc: String, channel: String, leaf: Int, reason: String? = nil) async throws {
        _ = try await backend.request(TackyWire.Mls.channelRemove(
            acc: acc, jid: channel, leaf: leaf, reason: reason.flatMap { $0.isEmpty ? nil : $0 }
        ))
    }

    /// The owner's setting: members' verified devices may fill in each other's history.
    func mlsChannelSet(_ acc: String, channel: String, historyFromMembers: Bool) async throws {
        _ = try await backend.request(TackyWire.Mls.channelSet(acc: acc, historyFromMembers: historyFromMembers, jid: channel))
    }

    /// Invite someone into an MLS channel: the only way in (nobody is added
    /// by others); they accept the invitation row with `muc accept_invite`.
    func mlsChannelInvite(_ acc: String, channel: String, to: String, reason: String? = nil) async throws -> TackyTypes.Muc2Invite {
        try await backend.call(TackyWire.Mls.channelInvite(
            acc: acc, jid: channel, to: to, reason: reason.flatMap { $0.isEmpty ? nil : $0 }
        ))
    }

    /// A voice call's frame keys over its channel's MLS group (mls-1 §12).
    func mlsVoiceKeys(_ acc: String, channel: String) async throws -> TackyTypes.MlsVoiceKeys {
        try await backend.call(TackyWire.Mls.voiceKeys(acc: acc, jid: channel))
    }

    /// A text channel with requirements (an MLS channel: `requires` = [MlsChannelRules.namespace]).
    func muc2CreateChannel(
        _ acc: String, room: String, slug: String, name: String, kind: String, category: String? = nil,
        requires: [String]
    ) async throws -> TackyTypes.Muc2Created {
        try await backend.call(TackyWire.Muc2.createChannel(
            acc: acc, room: room, slug: slug, category: category.flatMap { $0.isEmpty ? nil : $0 },
            kind: kind, name: name, requires: requires.isEmpty ? nil : requires
        ))
    }
}
