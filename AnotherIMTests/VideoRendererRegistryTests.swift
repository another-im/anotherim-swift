import XCTest
@preconcurrency import WebRTC
@testable import AnotherIM

/// A second renderer of the peer's video: it gets the frames only while attached, follows a new track and goes with
/// the track; the screen's views get none meanwhile.
@MainActor
final class VideoRendererRegistryTests: XCTestCase {
    private final class Renderer: NSObject, RTCVideoRenderer, @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0

        var frames: Int {
            lock.withLock { count }
        }

        func setSize(_: CGSize) {}

        func renderFrame(_ frame: RTCVideoFrame?) {
            guard frame != nil else { return }
            lock.withLock { count += 1 }
        }
    }

    private let factory = RTCPeerConnectionFactory()

    private func track() -> (RTCVideoTrack, RTCVideoSource) {
        let source = factory.videoSource()
        return (factory.videoTrack(with: source, trackId: UUID().uuidString), source)
    }

    private func send(_ source: RTCVideoSource) {
        let buffer = RTCI420Buffer(width: 16, height: 16)
        let frame = RTCVideoFrame(buffer: buffer, rotation: ._0, timeStampNs: Int64(Date().timeIntervalSince1970 * 1_000_000_000))
        source.capturer(RTCVideoCapturer(delegate: source), didCapture: frame)
    }

    func testTheExtraRendererGetsTheFramesOnlyWhileAttached() async {
        let registry = VideoRendererRegistry()
        let (remote, source) = track()
        let renderer = Renderer()
        registry.setTrack(RTCVideoTrackBox(remote), kind: .remote)
        send(source)
        registry.attachExtraRemote(renderer)
        send(source)
        await waitUntil { renderer.frames == 1 }
        registry.detachExtraRemote()
        send(source)
        await settle()
        XCTAssertEqual(renderer.frames, 1)
    }

    func testTheExtraRendererFollowsANewTrackAndGoesWithIt() async {
        let registry = VideoRendererRegistry()
        let (first, firstSource) = track()
        let (second, secondSource) = track()
        let renderer = Renderer()
        registry.setTrack(RTCVideoTrackBox(first), kind: .remote)
        registry.attachExtraRemote(renderer)
        registry.setTrack(RTCVideoTrackBox(second), kind: .remote)
        send(firstSource)
        send(secondSource)
        await waitUntil { renderer.frames == 1 }
        registry.setTrack(nil, kind: .remote)
        send(secondSource)
        await settle()
        XCTAssertEqual(renderer.frames, 1)
    }

    func testTheScreensViewsGetNoFramesWhileTheExtraRendererIsAttachedAndAgainAfter() async {
        let registry = VideoRendererRegistry()
        let (remote, remoteSource) = track()
        let (local, localSource) = track()
        let remoteView = Renderer()
        let localView = Renderer()
        let extra = Renderer()
        registry.setTrack(RTCVideoTrackBox(remote), kind: .remote)
        registry.setTrack(RTCVideoTrackBox(local), kind: .local)
        registry.install(remoteView, kind: .remote)
        registry.attachExtraRemote(extra)
        registry.install(localView, kind: .local)
        send(remoteSource)
        send(localSource)
        await waitUntil { extra.frames == 1 }
        await settle()
        XCTAssertEqual(remoteView.frames, 0)
        XCTAssertEqual(localView.frames, 0, "one put up meanwhile waits too")
        registry.detachExtraRemote()
        send(remoteSource)
        send(localSource)
        await waitUntil { remoteView.frames == 1 && localView.frames == 1 }
        XCTAssertEqual(extra.frames, 1)
    }
}
