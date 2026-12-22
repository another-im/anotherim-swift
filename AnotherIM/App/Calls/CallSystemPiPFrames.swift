import AVFoundation
import CoreMedia
import CoreVideo
@preconcurrency import WebRTC

/// The peer's frames for the system's picture in picture, from WebRTC's thread straight to the renderer of an
/// `AVSampleBufferDisplayLayer`, which takes them from any thread: a frame in an IOSurface pixel buffer (the hardware
/// decoder's) is wrapped as it is, an I420 one (a software decoder's) copied into a pooled IOSurface buffer. Only a
/// change of the picture's size or turn goes to the main thread. It is on the peer's track only while picture in
/// picture shows (`VideoRendererRegistry.attachExtraRemote`).
final class CallSystemPiPFrames: NSObject, RTCVideoRenderer, @unchecked Sendable {
    /// The picture upright: its size once turned and the quarter turns, clockwise, that put it so.
    struct Geometry: Equatable, Sendable {
        let size: CGSize
        let quarterTurns: Int

        init(width: Int, height: Int, rotation: RTCVideoRotation) {
            quarterTurns = rotation.rawValue / 90 % 4
            size = quarterTurns.isMultiple(of: 2) ? CGSize(width: width, height: height) : CGSize(width: height, height: width)
        }

        var transform: CGAffineTransform {
            CGAffineTransform(rotationAngle: CGFloat(quarterTurns) * .pi / 2)
        }
    }

    private let renderer: AVSampleBufferVideoRenderer
    private let geometryChanged: @MainActor @Sendable (Geometry) -> Void
    /// everything below is behind it: WebRTC calls from its thread, `isEnabled` is set from the main one
    private let lock = NSLock()
    private var enabled = false
    private var geometry: Geometry?
    private var pool: CVPixelBufferPool?
    private var poolSize = (width: 0, height: 0)
    private var format: CMVideoFormatDescription?

    init(renderer: AVSampleBufferVideoRenderer, geometryChanged: @escaping @MainActor @Sendable (Geometry) -> Void) {
        self.renderer = renderer
        self.geometryChanged = geometryChanged
    }

    /// frames are dropped at once while off
    var isEnabled: Bool {
        get { lock.withLock { enabled } }
        set { lock.withLock { enabled = newValue } }
    }

    func setSize(_: CGSize) {}

    func renderFrame(_ frame: RTCVideoFrame?) {
        lock.lock()
        defer { lock.unlock() }
        guard enabled, let frame, let pixelBuffer = pixelBuffer(of: frame.buffer) else { return }
        let geometry = Geometry(width: CVPixelBufferGetWidth(pixelBuffer), height: CVPixelBufferGetHeight(pixelBuffer), rotation: frame.rotation)
        if geometry != self.geometry {
            self.geometry = geometry
            let geometryChanged = geometryChanged
            Task { @MainActor in geometryChanged(geometry) }
        }
        if renderer.status == .failed {
            renderer.flush()
        }
        guard renderer.isReadyForMoreMediaData, let sample = Self.sampleBuffer(pixelBuffer, format: &format) else { return }
        renderer.enqueue(sample)
    }

    private func pixelBuffer(of buffer: any RTCVideoFrameBuffer) -> CVPixelBuffer? {
        if let native = buffer as? RTCCVPixelBuffer, !native.requiresCropping(), CVPixelBufferGetIOSurface(native.pixelBuffer) != nil {
            return native.pixelBuffer
        }
        let planar = buffer.toI420()
        let size = (width: Int(planar.width), height: Int(planar.height))
        if pool == nil || poolSize != size {
            pool = Self.makePool(width: size.width, height: size.height)
            poolSize = size
        }
        guard let pool, let target = Self.take(from: pool), Self.copy(planar, into: target) else { return nil }
        return target
    }

    /// NV12 buffers backed by IOSurfaces, as the display layer wants them
    static func makePool(width: Int, height: Int) -> CVPixelBufferPool? {
        let attributes: [CFString: Any] = [
            kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
            kCVPixelBufferWidthKey: width,
            kCVPixelBufferHeightKey: height,
            kCVPixelBufferIOSurfacePropertiesKey: [:] as [CFString: Any]
        ]
        var pool: CVPixelBufferPool?
        CVPixelBufferPoolCreate(nil, [kCVPixelBufferPoolMinimumBufferCountKey: 4] as CFDictionary, attributes as CFDictionary, &pool)
        return pool
    }

    /// nil past five buffers held at once: the frame is dropped rather than the pool grown
    private static func take(from pool: CVPixelBufferPool) -> CVPixelBuffer? {
        var buffer: CVPixelBuffer?
        let limit = [kCVPixelBufferPoolAllocationThresholdKey: 5] as CFDictionary
        guard CVPixelBufferPoolCreatePixelBufferWithAuxAttributes(nil, pool, limit, &buffer) == kCVReturnSuccess else { return nil }
        return buffer
    }

    /// I420's three planes into NV12's two: the luma rows as they are, the chroma interleaved
    static func copy(_ source: any RTCI420BufferProtocol, into target: CVPixelBuffer) -> Bool {
        let width = Int(source.width)
        let height = Int(source.height)
        guard CVPixelBufferGetPixelFormatType(target) == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
              CVPixelBufferGetWidthOfPlane(target, 0) == width,
              CVPixelBufferGetHeightOfPlane(target, 0) == height,
              CVPixelBufferLockBaseAddress(target, []) == kCVReturnSuccess
        else { return false }
        defer { CVPixelBufferUnlockBaseAddress(target, []) }
        guard let luma = CVPixelBufferGetBaseAddressOfPlane(target, 0)?.assumingMemoryBound(to: UInt8.self),
              let chroma = CVPixelBufferGetBaseAddressOfPlane(target, 1)?.assumingMemoryBound(to: UInt8.self)
        else { return false }
        let lumaStride = CVPixelBufferGetBytesPerRowOfPlane(target, 0)
        let chromaStride = CVPixelBufferGetBytesPerRowOfPlane(target, 1)
        for row in 0 ..< height {
            (luma + row * lumaStride).update(from: source.dataY + row * Int(source.strideY), count: width)
        }
        let chromaWidth = Int(source.chromaWidth)
        for row in 0 ..< Int(source.chromaHeight) {
            let blue = source.dataU + row * Int(source.strideU)
            let red = source.dataV + row * Int(source.strideV)
            let line = chroma + row * chromaStride
            for column in 0 ..< chromaWidth {
                line[2 * column] = blue[column]
                line[2 * column + 1] = red[column]
            }
        }
        return true
    }

    /// the buffer as a sample shown at once, its format kept while the buffers match it
    static func sampleBuffer(_ pixelBuffer: CVPixelBuffer, format: inout CMVideoFormatDescription?) -> CMSampleBuffer? {
        if format?.matchesImageBuffer(pixelBuffer) != true {
            format = try? CMVideoFormatDescription(imageBuffer: pixelBuffer)
        }
        guard let format else { return nil }
        let timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: 30),
            presentationTimeStamp: CMTime(value: 0, timescale: 30),
            decodeTimeStamp: CMTime(value: 0, timescale: 30)
        )
        guard let sample = try? CMSampleBuffer(imageBuffer: pixelBuffer, formatDescription: format, sampleTiming: timing) else { return nil }
        sample.sampleAttachments[0][.displayImmediately] = true
        return sample
    }
}
