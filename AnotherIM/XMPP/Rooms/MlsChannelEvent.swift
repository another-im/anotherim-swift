import Foundation

/// `mls <ChannelStatus>` (libtacky 1.3.0-beta7, MLS-API.md): a MUC2
/// channel's MLS state changed -- joining, joined, a commit applied, an
/// unvouched device seen, left, removed, failed, turned off. Its fields are
/// `channel_status`'s, so the store keeps the event's copy as the status.
struct MlsChannelEvent: Equatable, Sendable {
    /// The channel, bare and lower case.
    var channel: String
    var status: TackyTypes.MlsChannelStatus

    static func from(_ event: TackyEvent) -> MlsChannelEvent? {
        guard event.module == "mls", event.name == "ChannelStatus",
            let args = event.decode(TackyTypes.MlsChannelStatusEvent.self)
        else { return nil }
        // The event's fields are the status's: read as one from what came.
        let status = TackyTypes.MlsChannelStatus(fromWire: args.raw)
        return MlsChannelEvent(channel: RoomAddress.room(args.jid), status: status)
    }
}
