import Foundation

// ponytail: calls on the Mac come with FeatureCalls (phase 5 of the UI redesign);
// until then the environment's calls answer nothing and ring nothing.

final class CallKitController: Sendable {
    enum EndReason { case failed }

    func reportIncoming(callID: UUID, name: String, video: Bool) async throws {}
    func reportEnded(callID: UUID, reason: EndReason) {}
}

@MainActor
final class CallsModel {
    var openStoreToAnswer: (() async -> Bool)?
    var onCallOver: (() async -> Void)?
    var activeAccount: BareJID? { nil }
    var hasLiveCall: Bool { false }

    init(runtime: XMPPRuntime, logger: AppLogger, callKit: CallKitController) {}

    func start() {}
    func stop() async {}
    func setForeground(_ foreground: Bool) {}
    func setCallsFromUnknownEnabled(_ enabled: Bool) {}
    func terminateActiveCall() async {}
    func reportIncomingVoIPPush(_ push: AppCallPush) async -> Bool { false }
}
