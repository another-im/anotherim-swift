import AnotherFormat
import AVFoundation

/// Voice notes as other clients have them: a recording made Ogg Opus before
/// it goes, and an Ogg Opus note made something AVAudioPlayer plays. The
/// system's own Opus codec (AudioToolbox) encodes and decodes; `OggOpus` frames.
public enum OpusCodec {
    enum Failure: Error { case unreadable, codec }

    private static let opus: AVAudioFormat? = {
        var description = AudioStreamBasicDescription(
            mSampleRate: 48000, mFormatID: kAudioFormatOpus, mFormatFlags: 0, mBytesPerPacket: 0,
            mFramesPerPacket: 960, mBytesPerFrame: 0, mChannelsPerFrame: 1, mBitsPerChannel: 0, mReserved: 0
        )
        return AVAudioFormat(streamDescription: &description)
    }()

    private static let pcm = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48000, channels: 1, interleaved: false)

    /// The recording at `url` as an Ogg Opus file beside it (`.ogg`).
    public static func oggOpus(from url: URL) throws -> URL {
        let file = try AVAudioFile(forReading: url)
        guard let opus, let pcm, let resample = AVAudioConverter(from: file.processingFormat, to: pcm),
              let encode = AVAudioConverter(from: pcm, to: opus),
              let source = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))
        else { throw Failure.codec }
        try file.read(into: source)
        // The whole note at 48 kHz, then 20 ms Opus packets of it.
        let capacity = AVAudioFrameCount(Double(source.frameLength) * 48000 / file.processingFormat.sampleRate) + 4800
        guard let samples = AVAudioPCMBuffer(pcmFormat: pcm, frameCapacity: capacity) else { throw Failure.codec }
        var fed = false
        var problem: NSError?
        resample.convert(to: samples, error: &problem) { _, status in
            if fed { status.pointee = .endOfStream; return nil }
            fed = true
            status.pointee = .haveData
            return source
        }
        if problem != nil { throw Failure.codec }
        var packets: [Data] = []
        var given = false
        while true {
            let out = AVAudioCompressedBuffer(format: opus, packetCapacity: 64, maximumPacketSize: max(encode.maximumOutputPacketSize, 1500))
            let status = encode.convert(to: out, error: &problem) { _, status in
                if given { status.pointee = .endOfStream; return nil }
                given = true
                status.pointee = .haveData
                return samples
            }
            if status == .error { throw Failure.codec }
            for index in 0 ..< Int(out.packetCount) {
                guard let described = out.packetDescriptions?[index] else { continue }
                packets.append(Data(bytes: out.data.advanced(by: Int(described.mStartOffset)), count: Int(described.mDataByteSize)))
            }
            if status == .endOfStream || (status == .inputRanDry && out.packetCount == 0) { break }
        }
        guard !packets.isEmpty else { throw Failure.codec }
        let preSkip = encode.primeInfo.leadingFrames > 0 ? Int(encode.primeInfo.leadingFrames) : 312
        let target = url.deletingPathExtension().appendingPathExtension("ogg")
        try OggOpus.file(packets: packets, preSkip: preSkip).write(to: target)
        return target
    }

    /// An Ogg Opus note as a file AVAudioPlayer plays (`.caf` beside it); any other file as it is.
    public static func playable(_ url: URL) throws -> URL {
        guard let head = try? FileHandle(forReadingFrom: url).read(upToCount: 4), head == Data("OggS".utf8) else { return url }
        let target = url.deletingPathExtension().appendingPathExtension("caf")
        if FileManager.default.fileExists(atPath: target.path) { return target }
        guard let (packets, preSkip) = OggOpus.packets(try Data(contentsOf: url)), let opus, let pcm,
              let decode = AVAudioConverter(from: opus, to: pcm)
        else { throw Failure.unreadable }
        let output = try AVAudioFile(forWriting: target, settings: pcm.settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        var next = 0
        var skip = preSkip
        var problem: NSError?
        while next < packets.count {
            guard let out = AVAudioPCMBuffer(pcmFormat: pcm, frameCapacity: 48000) else { throw Failure.codec }
            let status = decode.convert(to: out, error: &problem) { _, status in
                guard next < packets.count else { status.pointee = .endOfStream; return nil }
                let packet = packets[next]
                next += 1
                let input = AVAudioCompressedBuffer(format: opus, packetCapacity: 1, maximumPacketSize: packet.count)
                packet.copyBytes(to: input.data.assumingMemoryBound(to: UInt8.self), count: packet.count)
                input.packetDescriptions?.pointee = AudioStreamPacketDescription(mStartOffset: 0, mVariableFramesInPacket: 0, mDataByteSize: UInt32(packet.count))
                input.packetCount = 1
                input.byteLength = UInt32(packet.count)
                status.pointee = .haveData
                return input
            }
            if status == .error { throw Failure.codec }
            // The encoder's priming samples are not part of the note.
            if skip > 0, out.frameLength > 0 {
                let dropped = min(skip, Int(out.frameLength))
                skip -= dropped
                if dropped < Int(out.frameLength), let channel = out.floatChannelData?[0] {
                    channel.update(from: channel.advanced(by: dropped), count: Int(out.frameLength) - dropped)
                }
                out.frameLength -= AVAudioFrameCount(dropped)
            }
            if out.frameLength > 0 { try output.write(from: out) }
        }
        return target
    }
}
