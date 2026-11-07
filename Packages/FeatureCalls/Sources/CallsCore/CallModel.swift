import AnotherModels
import Foundation
import Observation

/// The call screens' state: the call or group call in flight, whether the
/// screen is folded into a bar, and what the backend refused. A new call
/// unfolds the screen.
@MainActor
@Observable
public final class CallModel {
    /// What the line under the name says.
    public enum Status: Hashable, Sendable {
        case calling, ringing, connecting
        case incoming(video: Bool)
        /// The timer runs from `since`; nil: connected, time unknown.
        case connected(since: Date?)
        case over(Finish)
    }

    /// How a call ended, in the app's words.
    public enum Finish: Hashable, Sendable {
        case ended, declined, noAnswer, missed, answeredElsewhere
        /// The media path could not be made.
        case connectivity
        case failed
    }

    public let client: CallsClient
    public private(set) var state: CallsState
    /// The screen is folded into a bar over the app.
    public var isMinimized = false
    /// An action that failed, said once.
    public var error: String?

    public init(client: CallsClient) {
        self.client = client
        state = client.state()
    }

    /// A call or a group call is in flight (or just over).
    public var isActive: Bool { state.call != nil || state.group != nil }
    /// The call screen is up.
    public var isPresented: Bool { isActive && !isMinimized }

    /// Follow the backend's state while the app runs.
    public func follow() async {
        let changes = client.stateChanges()
        apply(client.state())
        for await state in changes {
            apply(state)
        }
    }

    func apply(_ new: CallsState) {
        let newCall = new.call.map { $0.id != state.call?.id } ?? false
        let newGroup = new.group.map { $0.room != state.group?.room } ?? false
        if newCall || newGroup { isMinimized = false }
        state = new
    }

    public func perform(_ action: CallAction) async {
        do {
            try await client.perform(action)
        } catch {
            self.error = error.localizedDescription
        }
    }

    /// `perform` from a button.
    public func send(_ action: CallAction) {
        Task { await perform(action) }
    }

    // MARK: Words

    public static func status(of call: OngoingCall) -> Status {
        switch call.phase {
        case .calling: .calling
        case .ringing: .ringing
        case .incoming: .incoming(video: call.video)
        case .connecting: .connecting
        case .connected: .connected(since: call.connectedAt)
        case .ended, .failed: .over(finish(of: call))
        }
    }

    /// A failure on the media path says so; anything else by its outcome.
    public static func finish(of call: OngoingCall) -> Finish {
        if call.phase == .failed {
            return call.reason.localizedCaseInsensitiveContains("media path") ? .connectivity : .failed
        }
        switch call.outcome ?? .ended {
        case .ended: return .ended
        case .declined: return .declined
        case .unanswered: return .noAnswer
        case .missed: return .missed
        case .otherDevice: return .answeredElsewhere
        case .failed: return .failed
        }
    }

    /// An ended outgoing call that did not get through may be placed again.
    public static func canCallAgain(_ call: OngoingCall) -> Bool {
        call.isOver && call.outgoing && call.outcome != .ended
    }
}
