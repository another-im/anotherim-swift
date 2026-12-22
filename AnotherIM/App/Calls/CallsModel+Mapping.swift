import CallKit
import Foundation

extension CallsModel {
    /// The bare JID of a `from`/`to` field, which the backend sends bare
    /// already; a resource is dropped if one ever appears.
    func bareJID(_ fullJID: String) -> BareJID? {
        let raw = fullJID.split(separator: "/", maxSplits: 1).first.map(String.init) ?? fullJID
        return try? BareJID(raw)
    }

    /// What CallKit is told when the backend reports the end of a call.
    nonisolated static func callKitReason(_ outcome: CallOutcome, direction: CallDirection) -> CXCallEndedReason {
        switch outcome {
        case .ended:
            .remoteEnded

        case .declined:
            direction == .incoming ? .declinedElsewhere : .remoteEnded

        case .missed, .unanswered:
            .unanswered

        case .otherDevice:
            direction == .incoming ? .answeredElsewhere : .remoteEnded

        case .failed, .unknown:
            .failed
        }
    }

    /// a `calls list` row's lifecycle word as the call's phase (the js client's `seededState`)
    nonisolated static func seededPhase(_ row: CallRow) -> CallPhase {
        let incoming = row.direction == "incoming" || row.direction == "in"
        switch row.state {
        case "proposed":
            return row.peerRinging ? .ringingOut : .placing

        case "ringing":
            return incoming ? .ringingIn : .ringingOut

        case "active":
            return .live

        default:
            // proceeded, new, connecting: media is being set up somewhere
            return .connecting
        }
    }

    /// a call the backend still has and this model lost, as far as its row says
    nonisolated static func recovered(_ row: CallRow, peer: BareJID, name: String, account: BareJID, route: CallAudioRoute) -> CallSnapshot {
        let incoming = row.direction == "incoming" || row.direction == "in"
        let phase = seededPhase(row)
        var call = CallSnapshot(
            id: row.sid, callKitID: UUID(), account: account, peer: peer, name: name,
            direction: incoming ? .incoming : .outgoing, phase: phase, connectedAt: phase == .live ? Date() : nil, route: route
        )
        let encryption = row.raw["encryption"].stringValue
        call.security = CallSecurity(
            encryption: encryption,
            trust: encryption == "omemo" ? row.raw["omemo_trust"].stringValue : "",
            sas: CallSASEmoji.parse(emoji: row.raw["sas_emoji"], names: row.raw["sas_names"])
        )
        call.peerMedia = CallPeerMedia(
            sendsVideo: row.videoRemote,
            videoMuted: row.raw["peer_video_muted"].boolValue,
            audioMuted: row.raw["peer_audio_muted"].boolValue,
            held: row.raw["peer_held"].boolValue
        )
        return call
    }
}
