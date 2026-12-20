import AVFoundation
import Combine
import Foundation
import XCTest
@testable import AnotherIM

/// what the model keeps around the call's screen: the screen kept awake, the fold and the small video's place going
/// with the call, the peer's state, the proximity sensor following the route, and the call published only when it
/// changes
@MainActor
final class CallsModelScreenTests: XCTestCase {
    private let account = try! BareJID("me@example.org") // swiftlint:disable:this force_try
    private let contact = try! BareJID("ann@example.org") // swiftlint:disable:this force_try
    private let callKit = FakeCallKit()

    func testTheScreenIsKeptAwakeWhileTheCallsScreenShowsAndLetSleepAtItsEnd() async throws {
        let (model, _) = try await makeModel()
        let awake = Flags()
        model.setScreenAwake = { awake.values.append($0) }
        await model.startCall(to: contact, account: account)
        XCTAssertEqual(awake.values, [true])
        model.fold()
        XCTAssertEqual(awake.values, [true, false])
        model.unfold()
        XCTAssertEqual(awake.values, [true, false, true])
        model.hangUp()
        await waitUntil { await MainActor.run { model.call?.isLive != true } }
        XCTAssertEqual(awake.values.last, false)
    }

    func testACallEndingFoldedLeavesNoScreen() async throws {
        let (model, transport) = try await makeModel()
        await model.startCall(to: contact, account: account)
        model.fold()
        XCTAssertEqual(model.screen.stage.fold, .bar)
        transport.emit("calls", "Ended", ["acc": .string(account.rawValue), "sid": "tk-out", "outcome": "declined"])
        await waitUntil { await MainActor.run { model.call == nil } }
        XCTAssertEqual(model.screen.stage, CallStage())
    }

    func testTheSmallVideosPlaceOutlivesTheFoldAndGoesWithTheCall() async throws {
        let (model, transport) = try await makeModel()
        await model.startCall(to: contact, account: account)
        model.screen.stage.tileCorner = .topLeading
        model.screen.stage.isSelfViewLarge = true
        model.fold()
        model.unfold()
        XCTAssertEqual(model.screen.stage.tileCorner, .topLeading)
        XCTAssertTrue(model.screen.stage.isSelfViewLarge)
        transport.emit("calls", "Ended", ["acc": .string(account.rawValue), "sid": "tk-out", "outcome": "declined"])
        await waitUntil { await MainActor.run { model.call?.isLive == false } }
        XCTAssertEqual(model.screen.stage.tileCorner, .topLeading, "kept while the ended call stays")
        model.close()
        XCTAssertEqual(model.screen.stage, CallStage())
    }

    func testARingingCallIsNeverFolded() async throws {
        let (model, transport) = try await makeModel()
        transport.emit("calls", "Incoming", ["acc": .string(account.rawValue), "sid": "tk-in", "from": .string(contact.rawValue), "video": false])
        await waitUntil { await MainActor.run { model.call?.id == "tk-in" } }
        model.fold()
        XCTAssertEqual(model.screen.stage.fold, .open)
    }

    func testThePeersStateIsKeptAndTheSameStateAgainIsNoChange() async throws {
        let (model, transport) = try await makeModel()
        await model.startCall(to: contact, account: account)
        let state: TackyArgs = ["acc": .string(account.rawValue), "sid": "tk-out", "held": 0, "audio_muted": 0, "video_muted": 1]
        transport.emit("calls", "PeerState", state)
        await waitUntil { await MainActor.run { model.call?.peerMedia.videoMuted == true } }
        let published = Flags()
        let watch = model.screen.$call.dropFirst().sink { _ in MainActor.assumeIsolated { published.values.append(true) } }
        defer { watch.cancel() }
        transport.emit("calls", "PeerState", state)
        transport.emit("calls", "PeerState", ["acc": .string(account.rawValue), "sid": "tk-out", "held": 1, "audio_muted": 1, "video_muted": 1])
        await waitUntil { await MainActor.run { model.call?.peerMedia.held == true } }
        XCTAssertEqual(model.call?.peerMedia.audioMuted, true)
        XCTAssertEqual(published.values.count, 1, "the same state again is not a change")
    }

    func testTheSensorFollowsTheRouteAndIsLetGoWhenTheCallIsOver() async throws {
        let (model, transport) = try await makeModel()
        let monitored = Flags()
        model.setProximityMonitored = { monitored.values.append($0) }
        model.audioOutputs = { [.builtInReceiver] }
        await model.startCall(to: contact, account: account)
        await waitUntil { await MainActor.run { model.call?.isKnownToCallKit == true } }
        XCTAssertNotEqual(monitored.values.last, true, "CallKit has it")
        let callKitID = try XCTUnwrap(model.call?.callKitID)
        callKit.deliver(.transactionFailed(.start, callKitID, "refused"))
        await waitUntil { await MainActor.run { model.call?.isKnownToCallKit == false } }
        XCTAssertEqual(monitored.values.last, true)
        model.audioOutputs = { [.builtInSpeaker] }
        NotificationCenter.default.post(name: AVAudioSession.routeChangeNotification, object: nil)
        await waitUntil { await MainActor.run { monitored.values.last == false } }
        model.audioOutputs = { [.builtInReceiver] }
        NotificationCenter.default.post(name: AVAudioSession.routeChangeNotification, object: nil)
        await waitUntil { await MainActor.run { monitored.values.last == true } }
        transport.emit("calls", "Ended", ["acc": .string(account.rawValue), "sid": "tk-out", "outcome": "ended"])
        await waitUntil { await MainActor.run { model.call?.isLive != true } }
        XCTAssertEqual(monitored.values.last, false)
    }

    func testTheScreensButtonsReachTheModel() async throws {
        let (model, _) = try await makeModel()
        await model.startCall(to: contact, account: account)
        model.screen.actions.toggleMute()
        XCTAssertEqual(model.call?.isMuted, true)
        model.screen.actions.fold()
        XCTAssertEqual(model.screen.stage.fold, .bar)
        model.screen.actions.unfold()
        XCTAssertEqual(model.screen.stage.fold, .open)
    }

    // MARK: - Helpers

    @MainActor private final class Flags {
        var values: [Bool] = []
    }

    private func makeModel() async throws -> (CallsModel, FakeTransport) {
        let (runtime, transport) = try await makeRuntime()
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
            .appendingPathComponent("callers.json")
        addTeardownBlock { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        transport.onSend = { [weak transport] frame in
            guard let transport, let token = frame.token else { return }
            transport.answer(token, frame.module == "calls" && frame.method == "start" ? "tk-out" : "")
        }
        let model = CallsModel(runtime: runtime, logger: AppLogger(), callKit: callKit, callersURL: url)
        model.microphonePermission = { true }
        model.setScreenAwake = { _ in }
        model.setProximityMonitored = { _ in }
        model.setSpeakerOverride = { _ in true }
        // the stranger rule is CallRingTests': here anyone rings
        model.setCallsFromStrangers([account.rawValue: true])
        await model.start()
        addTeardownBlock { await model.stop() }
        return (model, transport)
    }
}
