import AVFoundation
import CoreMedia
import XCTest
@preconcurrency import WebRTC
@testable import AnotherIM

/// The system's picture in picture without media: which call goes there, what it shows and says, the peer's frames
/// turned, copied into NV12 and wrapped as samples shown at once.
@MainActor
final class CallSystemPiPTests: XCTestCase {
    private let account = try! BareJID("me@example.org") // swiftlint:disable:this force_try
    private let contact = try! BareJID("ann@example.org") // swiftlint:disable:this force_try

    private func call(video: Bool = true, state: CallState = .connected) -> ActiveCall {
        ActiveCall(id: "tk-1", account: account, peer: contact, name: "Ann", direction: .outgoing, video: video, state: state)
    }

    // MARK: - Which call

    func testOnlyAConnectedVideoCallGoesToPictureInPicture() {
        XCTAssertTrue(CallPresentation.offersSystemPiP(call(), usesSystemPiP: true))
        XCTAssertFalse(CallPresentation.offersSystemPiP(nil, usesSystemPiP: true))
        XCTAssertFalse(CallPresentation.offersSystemPiP(call(video: false), usesSystemPiP: true), "a voice call has the bar alone")
        for state in [CallState.calling, .ringing, .connecting, .ended, .failed] {
            XCTAssertFalse(CallPresentation.offersSystemPiP(call(state: state), usesSystemPiP: true), "\(state)")
        }
        XCTAssertFalse(CallPresentation.offersSystemPiP(call(), usesSystemPiP: false), "the Mac has the bar alone")
    }

    func testTheScreenAndPictureInPictureShowThePeersVideoOnlyWhileItSends() {
        var peer = call()
        XCTAssertFalse(peer.isRemoteVideoReady)
        peer.isRemoteVideoAvailable = true
        XCTAssertTrue(peer.isRemoteVideoReady)
        peer.peerVideoMuted = true
        XCTAssertFalse(peer.isRemoteVideoReady, "their picture and Video paused, no frozen frame")
        peer.peerVideoMuted = false
        peer.peerHeld = true
        XCTAssertFalse(peer.isRemoteVideoReady, "their picture and On hold")
        peer.peerHeld = false
        peer.state = .connecting
        XCTAssertFalse(peer.isRemoteVideoReady)
    }

    func testPictureInPictureCaptionsOnlyAHoldOrAPausedVideo() {
        var peer = call()
        peer.peerAudioMuted = true
        XCTAssertNil(peer.peerPauseNote, "the microphone is the screen's to say")
        XCTAssertNotNil(peer.peerNote)
        peer.peerVideoMuted = true
        let paused = peer.peerPauseNote
        XCTAssertNotNil(paused)
        XCTAssertNotEqual(paused, peer.peerNote)
        XCTAssertTrue(peer.peerNote?.hasPrefix(paused ?? "-") == true)
        peer.peerHeld = true
        XCTAssertNotEqual(peer.peerPauseNote, paused, "on hold comes first")
        XCTAssertEqual(peer.peerPauseNote, peer.peerNote)
        var voice = call(video: false)
        voice.peerVideoMuted = true
        XCTAssertNil(voice.peerPauseNote)
    }

    // MARK: - The picture turned

    func testAQuarterTurnSwapsTheSidesAndTurnsClockwise() {
        typealias Geometry = CallSystemPiPFrames.Geometry
        let upright = Geometry(width: 640, height: 480, rotation: ._0)
        XCTAssertEqual(upright.size, CGSize(width: 640, height: 480))
        XCTAssertEqual(upright.transform, .identity)
        let quarter = Geometry(width: 640, height: 480, rotation: ._90)
        XCTAssertEqual(quarter.size, CGSize(width: 480, height: 640))
        XCTAssertEqual(quarter.quarterTurns, 1)
        XCTAssertEqual(quarter.transform.b, 1, accuracy: 1e-9)
        let half = Geometry(width: 640, height: 480, rotation: ._180)
        XCTAssertEqual(half.size, CGSize(width: 640, height: 480))
        XCTAssertEqual(half.transform.a, -1, accuracy: 1e-9)
        let threeQuarters = Geometry(width: 640, height: 480, rotation: ._270)
        XCTAssertEqual(threeQuarters.size, CGSize(width: 480, height: 640))
        XCTAssertEqual(threeQuarters.transform.b, -1, accuracy: 1e-9)
    }

    // MARK: - Frames

    private func i420(width: Int32, height: Int32) -> RTCI420Buffer {
        let chroma = Int((width + 1) / 2 * ((height + 1) / 2))
        let luma = (0 ..< Int(width * height)).map { UInt8($0) }
        let blue = (0 ..< chroma).map { UInt8(100 + $0) }
        let red = (0 ..< chroma).map { UInt8(200 + $0) }
        return RTCI420Buffer(width: width, height: height, dataY: luma, dataU: blue, dataV: red)
    }

    private func pooled(width: Int, height: Int) throws -> CVPixelBuffer {
        let pool = try XCTUnwrap(CallSystemPiPFrames.makePool(width: width, height: height))
        var buffer: CVPixelBuffer?
        XCTAssertEqual(CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer), kCVReturnSuccess)
        return try XCTUnwrap(buffer)
    }

    func testAnI420FrameIsCopiedIntoAnIOSurfaceNV12Buffer() throws {
        let target = try pooled(width: 4, height: 2)
        XCTAssertNotNil(CVPixelBufferGetIOSurface(target))
        XCTAssertTrue(CallSystemPiPFrames.copy(i420(width: 4, height: 2), into: target))
        CVPixelBufferLockBaseAddress(target, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(target, .readOnly) }
        let luma = try XCTUnwrap(CVPixelBufferGetBaseAddressOfPlane(target, 0)?.assumingMemoryBound(to: UInt8.self))
        let lumaStride = CVPixelBufferGetBytesPerRowOfPlane(target, 0)
        XCTAssertEqual(Array(UnsafeBufferPointer(start: luma, count: 4)), [0, 1, 2, 3])
        XCTAssertEqual(Array(UnsafeBufferPointer(start: luma + lumaStride, count: 4)), [4, 5, 6, 7])
        let chroma = try XCTUnwrap(CVPixelBufferGetBaseAddressOfPlane(target, 1)?.assumingMemoryBound(to: UInt8.self))
        XCTAssertEqual(Array(UnsafeBufferPointer(start: chroma, count: 4)), [100, 200, 101, 201])
    }

    func testAnOddSizedFrameKeepsItsLastChromaColumn() throws {
        let target = try pooled(width: 3, height: 3)
        XCTAssertTrue(CallSystemPiPFrames.copy(i420(width: 3, height: 3), into: target))
        CVPixelBufferLockBaseAddress(target, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(target, .readOnly) }
        let chroma = try XCTUnwrap(CVPixelBufferGetBaseAddressOfPlane(target, 1)?.assumingMemoryBound(to: UInt8.self))
        let chromaStride = CVPixelBufferGetBytesPerRowOfPlane(target, 1)
        XCTAssertEqual(Array(UnsafeBufferPointer(start: chroma + chromaStride, count: 4)), [102, 202, 103, 203])
    }

    func testAFrameOfAnotherSizeIsNotCopied() throws {
        XCTAssertFalse(CallSystemPiPFrames.copy(i420(width: 4, height: 4), into: try pooled(width: 4, height: 2)))
    }

    func testABufferBecomesASampleShownAtOnceItsFormatKeptWhileItMatches() throws {
        var format: CMVideoFormatDescription?
        let first = try pooled(width: 4, height: 2)
        let sample = try XCTUnwrap(CallSystemPiPFrames.sampleBuffer(first, format: &format))
        XCTAssertTrue(sample.imageBuffer === first)
        XCTAssertEqual(sample.sampleAttachments.first?[.displayImmediately] as? Bool, true)
        let kept = try XCTUnwrap(format)
        _ = CallSystemPiPFrames.sampleBuffer(try pooled(width: 4, height: 2), format: &format)
        XCTAssertTrue(format === kept)
        _ = CallSystemPiPFrames.sampleBuffer(try pooled(width: 8, height: 4), format: &format)
        XCTAssertFalse(format === kept)
        XCTAssertEqual(format?.dimensions.width, 8)
    }

    func testFramesReachTheLayerOnlyWhileOnAndATurnIsToldOnce() async {
        let layer = AVSampleBufferDisplayLayer()
        let told = Told()
        let frames = CallSystemPiPFrames(renderer: layer.sampleBufferRenderer) { told.values.append($0) }
        let frame = RTCVideoFrame(buffer: i420(width: 4, height: 2), rotation: ._90, timeStampNs: 0)
        frames.renderFrame(frame)
        await settle()
        XCTAssertTrue(told.values.isEmpty, "off: dropped at once")
        frames.isEnabled = true
        frames.renderFrame(frame)
        frames.renderFrame(frame)
        await waitUntil { await MainActor.run { !told.values.isEmpty } }
        await settle()
        XCTAssertEqual(told.values.map(\.size), [CGSize(width: 2, height: 4)])
    }

    @MainActor private final class Told {
        var values: [CallSystemPiPFrames.Geometry] = []
    }
}
