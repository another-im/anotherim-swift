import Foundation

/// What a room's model needs from the app, injected so the model runs (and
/// is tested) over any runtime: the app builds it from `AppEnvironment`
/// (`RoomViewModel+App.swift`), the tests from a fake transport.
struct RoomEnvironment {
    let api: @MainActor () -> TackyAPI?
    let runtime: @MainActor () -> XMPPRuntime?
    /// The call model, asked whether another call holds the line.
    let audio: @MainActor () -> GroupCallAudio?
    let log: @MainActor (_ operation: String, _ owner: BareJID, _ room: BareJID, _ error: any Error) -> Void
    /// The rooms that ended this session, app-wide: a room destroyed while
    /// its chat was closed is still not offered a Join.
    var destroyedRooms: @MainActor () -> DestroyedRooms? = { nil }
    /// The account's block list as the app keeps it; nil until heard.
    var blocked: @MainActor (BareJID) -> Set<String>? = { _ in nil }
}

/// What a group call needs to know of the calls on the device: a live 1:1
/// call holds the audio session, so a group call is refused meanwhile. The
/// group call's own session follows its `groupcall` events (`CallsModel`).
@MainActor
protocol GroupCallAudio: AnyObject {
    var hasLiveOneToOneCall: Bool { get }
}
