import AVFoundation
import Foundation
import XCTest
@testable import AnotherIM

/// the camera in a call that starts as voice: its permission, a video line the call has or one offered, the peer's
/// word on it (taken, refused, never given, crossed by the peer's own), the peer's video added while ours stays off,
/// an incoming video call answered with the camera off, the loudspeaker a camera turned on takes, CallKit's video and
/// the camera held off while the app is away
@MainActor
final class CallCameraTests: XCTestCase {
    private let account = try! BareJID("me@example.org") // swiftlint:disable:this force_try
    private let contact = try! BareJID("ann@example.org") // swiftlint:disable:this force_try
    private let sid = "tk-out"
    private let pc = "pc-1"

    // MARK: - Placing

    func testACallStartsAsVoice() async throws {
        let rig = try await makeModel()
        let model = rig.model
        let transport = rig.transport
        await model.startCall(to: contact, account: account)
        XCTAssertEqual(transport.last("calls", "start")?.args["video"].boolValue, false)
        XCTAssertEqual(model.call?.camera, .off)
    }

    // MARK: - Our offer of video

    func testAnOfferTheEngineCannotMakeIsRefusedAndTheCallGoesOn() async throws {
        let rig = try await liveCall()
        let model = rig.model
        let transport = rig.transport
        let media = rig.media
        model.toggleCamera()
        await waitUntil { await media.offered == ["pc-1"] }
        XCTAssertEqual(model.call?.camera, .pending)
        renegotiated(transport, local: 0, remote: 0, rejected: "the media backend does not renegotiate")
        await waitUntil { await MainActor.run { model.call?.camera == .refused(.engine) } }
        XCTAssertNotNil(model.call?.notice)
        XCTAssertEqual(model.call?.phase, .live)
        await waitUntil { await media.wanted.last == false }
        XCTAssertNil(transport.last("calls", "set_video"), "no video line: nothing to mute")
    }

    func testAnOfferThePeerRefusesSaysSo() async throws {
        let rig = try await liveCall()
        let model = rig.model
        let transport = rig.transport
        let media = rig.media
        model.toggleCamera()
        await waitUntil { await media.offered.count == 1 }
        renegotiated(transport, local: 0, remote: 0, rejected: "the peer refused the content-add (not-acceptable)")
        await waitUntil { await MainActor.run { model.call?.camera == .refused(.peer) } }
    }

    func testAnOfferNobodyAnswersGivesUp() async throws {
        let rig = try await liveCall()
        let model = rig.model
        let media = rig.media
        model.cameraPendingLimit = .milliseconds(50)
        model.toggleCamera()
        await waitUntil { await media.offered.count == 1 }
        await waitUntil { await MainActor.run { model.call?.camera == .refused(.engine) } }
        await waitUntil { await media.wanted.last == false }
    }

    func testAnOfferTakenTurnsTheCameraOn() async throws {
        let rig = try await liveCall()
        let model = rig.model
        let transport = rig.transport
        let media = rig.media
        model.toggleCamera()
        await waitUntil { await media.offered.count == 1 }
        let capturing = await media.wanted.last
        XCTAssertEqual(capturing, true, "the camera captures while it is offered")
        renegotiated(transport, local: 1, remote: 0)
        await waitUntil { await MainActor.run { model.call?.camera == .on } }
        XCTAssertNil(transport.last("calls", "set_video"), "the engine takes a new line as on")
    }

    func testAnOfferCrossedByThePeersIsMadeAgainOnceThePeersIsOver() async throws {
        let rig = try await liveCall()
        let model = rig.model
        let transport = rig.transport
        let media = rig.media
        model.toggleCamera()
        await waitUntil { await media.offered.count == 1 }
        renegotiated(transport, local: 0, remote: 0, rejected: "a renegotiation is under way")
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(model.call?.camera, .pending, "the peer's own offer is coming")
        XCTAssertNil(model.call?.notice)
        renegotiated(transport, local: 0, remote: 1)
        await waitUntil { await media.offered.count == 2 }
        XCTAssertEqual(model.call?.camera, .pending)
        XCTAssertEqual(model.call?.peerMedia.sendsVideo, true)
        renegotiated(transport, local: 1, remote: 1)
        await waitUntil { await MainActor.run { model.call?.camera == .on } }
    }

    func testANewAskClearsTheOldRefusalAtOnce() async throws {
        let rig = try await liveCall()
        let model = rig.model
        let transport = rig.transport
        let media = rig.media
        model.toggleCamera()
        await waitUntil { await media.offered.count == 1 }
        renegotiated(transport, local: 0, remote: 0, rejected: "the peer refused the content-add (not-acceptable)")
        await waitUntil { await MainActor.run { model.call?.camera == .refused(.peer) } }
        XCTAssertNotNil(model.call?.notice)
        model.toggleCamera()
        XCTAssertEqual(model.call?.camera, .pending)
        XCTAssertNil(model.call?.notice)
    }

    func testACameraWithoutPermissionIsRefusedAndNothingIsOffered() async throws {
        let rig = try await liveCall()
        let model = rig.model
        let media = rig.media
        model.cameraPermission = { false }
        model.toggleCamera()
        await waitUntil { await MainActor.run { model.call?.camera == .refused(.permission) } }
        XCTAssertEqual(model.call?.notice, String(localized: "Call.notice.cameraPermission"))
        let offered = await media.offered
        XCTAssertTrue(offered.isEmpty)
    }

    // MARK: - A line the call has

    func testALineTheCallHasTakesTheCameraAndOffIsAMute() async throws {
        let rig = try await liveCall()
        let model = rig.model
        let transport = rig.transport
        let media = rig.media
        await media.setSlot(true)
        model.toggleCamera()
        await waitUntil { await media.slotsAsked.count == 1 }
        await model.handleMedia(.localVideo(pc: pc, available: true))
        XCTAssertEqual(model.call?.camera, .on)
        let offered = await media.offered
        XCTAssertTrue(offered.isEmpty)
        model.toggleCamera()
        XCTAssertEqual(model.call?.camera, .off)
        await waitUntil { transport.last("calls", "set_video")?.args["on"] == 0 }
        await waitUntil { await media.wanted.last == false }
    }

    func testACameraAskedForBeforeTheCallIsLiveComesOnOnceItIs() async throws {
        let rig = try await makeModel()
        let model = rig.model
        let transport = rig.transport
        let media = rig.media
        await model.startCall(to: contact, account: account)
        model.ledger.pc = pc
        model.toggleCamera()
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(model.call?.camera, .pending)
        let early = await media.offered
        XCTAssertTrue(early.isEmpty)
        transport.emit("calls", "Active", ["acc": .string(account.rawValue), "sid": .string(sid)])
        await waitUntil { await media.offered == ["pc-1"] }
    }

    // MARK: - The peer's video

    func testThePeerAddingVideoShowsTheirsAndLeavesOursOff() async throws {
        let rig = try await liveCall()
        let model = rig.model
        let transport = rig.transport
        let media = rig.media
        renegotiated(transport, local: 0, remote: 1)
        await waitUntil { await MainActor.run { model.call?.peerMedia.sendsVideo == true } }
        XCTAssertEqual(model.call?.camera, .off)
        await model.handleMedia(.remoteVideo(pc: pc, available: true))
        XCTAssertTrue(model.call?.showsPeerVideo == true)
        XCTAssertNil(transport.last("calls", "set_video"), "taken to receive only: nothing of ours to mute")
        let wanted = await media.wanted
        XCTAssertFalse(wanted.contains(true), "our camera never captured")
    }

    func testThePeerRemovingTheLineOurCameraIsOnTurnsItOff() async throws {
        let rig = try await liveCall()
        let model = rig.model
        let transport = rig.transport
        let media = rig.media
        model.toggleCamera()
        await waitUntil { await media.offered.count == 1 }
        renegotiated(transport, local: 1, remote: 0)
        await waitUntil { await MainActor.run { model.call?.camera == .on } }
        renegotiated(transport, local: 0, remote: 0)
        await waitUntil { await MainActor.run { model.call?.camera == .off } }
        await waitUntil { await media.wanted.last == false }
        XCTAssertNil(model.call?.notice)
    }

    func testAnIncomingVideoCallRingsAsVideoAndIsAnsweredWithTheCameraOff() async throws {
        let rig = try await makeModel()
        let model = rig.model
        let transport = rig.transport
        let media = rig.media
        let callKit = rig.callKit
        transport.emit("calls", "Incoming", ["acc": .string(account.rawValue), "sid": "tk-in", "from": .string(contact.rawValue), "video": true])
        await waitUntil { await MainActor.run { model.call?.isKnownToCallKit == true } }
        let callID = try XCTUnwrap(model.call?.callKitID)
        XCTAssertEqual(callKit.ringsWithVideo(callID), true)
        model.accept()
        await waitUntil { transport.sentMethods.contains("calls accept") }
        model.ledger.pc = pc
        transport.emit("calls", "Active", ["acc": .string(account.rawValue), "sid": "tk-in"])
        await waitUntil { transport.last("calls", "set_video")?.args["on"] == 0 }
        XCTAssertEqual(model.call?.camera, .off)
        let wanted = await media.wanted
        XCTAssertFalse(wanted.contains(true), "the camera never captured")
    }

    // MARK: - The route

    func testACameraTurnedOnMovesTheEarpieceToTheSpeaker() async throws {
        let speaker = Recorded()
        let rig = try await liveCall(outputs: [.builtInReceiver]) { $0.setSpeakerOverride = { on in await speaker.add(on) } }
        let model = rig.model
        let media = rig.media
        XCTAssertEqual(model.call?.route, .receiver)
        await media.setSlot(true)
        model.toggleCamera()
        await waitUntil { await media.slotsAsked.count == 1 }
        await model.handleMedia(.localVideo(pc: pc, available: true))
        await waitUntil { await speaker.values == [true] }
        await waitUntil { await MainActor.run { model.call?.route == .speaker } }
        model.toggleCamera()
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(model.call?.route, .speaker, "the camera off leaves the speaker on")
    }

    func testACameraTurnedOnLeavesAHeadsetAlone() async throws {
        let speaker = Recorded()
        let rig = try await liveCall(outputs: [.headphones]) { $0.setSpeakerOverride = { on in await speaker.add(on) } }
        let model = rig.model
        let media = rig.media
        await media.setSlot(true)
        model.toggleCamera()
        await waitUntil { await media.slotsAsked.count == 1 }
        await model.handleMedia(.localVideo(pc: pc, available: true))
        XCTAssertEqual(model.call?.camera, .on)
        try await Task.sleep(for: .milliseconds(50))
        let told = await speaker.values
        XCTAssertTrue(told.isEmpty)
        XCTAssertEqual(model.call?.route, .headset)
    }

    // MARK: - CallKit and the app away

    func testCallKitHearsOfVideoAsItComesAndGoes() async throws {
        let rig = try await liveCall()
        let model = rig.model
        let media = rig.media
        let callKit = rig.callKit
        let callID = try XCTUnwrap(model.call?.callKitID)
        XCTAssertTrue(model.call?.isKnownToCallKit == true)
        await media.setSlot(true)
        model.toggleCamera()
        await waitUntil { await media.slotsAsked.count == 1 }
        await model.handleMedia(.localVideo(pc: pc, available: true))
        XCTAssertEqual(callKit.reports.last, .video(callID, true))
        model.toggleCamera()
        XCTAssertEqual(callKit.reports.last, .video(callID, false))
        XCTAssertEqual(callKit.reports.filter { if case .video = $0 { true } else { false } }.count, 2)
    }

    func testTheCameraIsHeldOffAwayAndOnAgainBackWithoutTheUsersChoiceChanging() async throws {
        let rig = try await liveCall()
        let model = rig.model
        let transport = rig.transport
        let media = rig.media
        await media.setSlot(true)
        model.toggleCamera()
        await waitUntil { await media.slotsAsked.count == 1 }
        await model.handleMedia(.localVideo(pc: pc, available: true))
        model.setForeground(false)
        await waitUntil { transport.last("calls", "set_video")?.args["on"] == 0 }
        XCTAssertEqual(model.call?.camera, .on)
        XCTAssertEqual(model.call?.isCameraPausedAway, true)
        let away = await media.wanted.last
        XCTAssertEqual(away, false)
        model.setForeground(true)
        await waitUntil { transport.last("calls", "set_video")?.args["on"] == 1 }
        XCTAssertEqual(model.call?.isCameraPausedAway, false)
        XCTAssertEqual(transport.calls("calls", "set_video").count, 2)
    }

    func testTheCameraRunsAwayInPictureInPictureUntilTheSystemTakesIt() async throws {
        let rig = try await liveCall()
        let model = rig.model
        let transport = rig.transport
        let media = rig.media
        await media.setSlot(true)
        model.toggleCamera()
        await waitUntil { await media.slotsAsked.count == 1 }
        await model.handleMedia(.localVideo(pc: pc, available: true))
        model.cameraAccessChanged(multitasking: true, interrupted: false)
        model.setSystemPiPActive(true)
        model.setForeground(false)
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertNil(transport.last("calls", "set_video"), "picture in picture lets the camera run")
        model.cameraAccessChanged(multitasking: true, interrupted: true)
        await waitUntil { transport.last("calls", "set_video")?.args["on"] == 0 }
        model.cameraAccessChanged(multitasking: true, interrupted: false)
        await waitUntil { transport.last("calls", "set_video")?.args["on"] == 1 }
    }
}

// MARK: - Helpers
extension CallCameraTests {
    /// the camera's media layer for the tests: what it was asked, and a line for the camera or none
    actor FakeCallMedia: CallCameraMedia {
        private(set) var slot = false
        private(set) var slotsAsked: [String] = []
        private(set) var offered: [String] = []
        private(set) var wanted: [Bool] = []

        func setSlot(_ has: Bool) {
            slot = has
        }

        func useCameraSlot(pc: String) -> Bool {
            slotsAsked.append(pc)
            return slot
        }

        func addVideo(pc: String) -> Bool {
            offered.append(pc)
            return true
        }

        func setCameraWanted(_ wanted: Bool) {
            self.wanted.append(wanted)
        }

        func switchCamera() {}
    }

    actor Recorded {
        private(set) var values: [Bool] = []

        func add(_ value: Bool) -> Bool {
            values.append(value)
            return true
        }
    }

    func renegotiated(_ transport: FakeTransport, local: Int, remote: Int, rejected reason: String? = nil) {
        var args: TackyArgs = ["acc": .string(account.rawValue), "sid": .string(sid), "video_local": .number(Double(local)), "video_remote": .number(Double(remote))]
        if let reason {
            args["rejected"] = 1
            args["reason"] = .string(reason)
        }
        transport.emit("calls", "Renegotiated", args)
    }

    /// a voice call placed and live, its connection known
    func liveCall(
        outputs: [AVAudioSession.Port] = [.builtInReceiver],
        configure: (CallsModel) -> Void = { _ in }
    ) async throws -> Rig {
        let rig = try await makeModel()
        let model = rig.model
        model.audioOutputs = { outputs }
        configure(model)
        await model.startCall(to: contact, account: account)
        model.ledger.pc = pc
        rig.transport.emit("calls", "Active", ["acc": .string(account.rawValue), "sid": .string(sid)])
        await waitUntil { await MainActor.run { model.call?.phase == .live && model.call?.isKnownToCallKit == true } }
        return rig
    }

    struct Rig {
        let model: CallsModel
        let transport: FakeTransport
        let media: FakeCallMedia
        let callKit: FakeCallKit
    }

    func makeModel() async throws -> Rig {
        let (runtime, transport) = try await makeRuntime()
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
            .appendingPathComponent("callers.json")
        addTeardownBlock { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        transport.onSend = { [weak transport, sid] frame in
            guard let transport, let token = frame.token else { return }
            transport.answer(token, frame.module == "calls" && frame.method == "start" ? .string(sid) : "")
        }
        let callKit = FakeCallKit()
        let media = FakeCallMedia()
        let model = CallsModel(runtime: runtime, logger: AppLogger(), callKit: callKit, callersURL: url)
        model.cameraMedia = media
        model.microphonePermission = { true }
        model.cameraPermission = { true }
        model.setScreenAwake = { _ in }
        model.setProximityMonitored = { _ in }
        model.setSpeakerOverride = { _ in true }
        model.audioOutputs = { [.builtInReceiver] }
        model.setForeground(true)
        // the stranger rule is CallRingTests': here anyone rings
        model.setCallsFromStrangers([account.rawValue: true])
        await model.start()
        addTeardownBlock { await model.stop() }
        return Rig(model: model, transport: transport, media: media, callKit: callKit)
    }
}
