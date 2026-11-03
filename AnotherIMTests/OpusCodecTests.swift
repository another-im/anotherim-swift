import AnotherComponents
import AVFoundation
import UniformTypeIdentifiers
import XCTest

/// A voice note through the system's Opus codec and back: Ogg Opus made from
/// a recording, and an Ogg Opus note made something AVAudioPlayer plays.
final class OpusCodecTests: XCTestCase {
    func testARecordingBecomesOggOpusAndPlaysBackAtItsLength() throws {
        let format = try XCTUnwrap(AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 24000, channels: 1, interleaved: false))
        let source = FileManager.default.temporaryDirectory.appendingPathComponent("tone-\(UUID().uuidString).caf")
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 48000))
        buffer.frameLength = 48000
        let samples = try XCTUnwrap(buffer.floatChannelData?[0])
        for index in 0 ..< 48000 { samples[index] = sinf(Float(index) * 2 * .pi * 440 / 24000) * 0.3 }
        try AVAudioFile(forWriting: source, settings: format.settings).write(from: buffer)

        let ogg = try OpusCodec.oggOpus(from: source)
        XCTAssertEqual(ogg.pathExtension, "ogg")
        XCTAssertEqual(try FileHandle(forReadingFrom: ogg).read(upToCount: 4), Data("OggS".utf8))
        XCTAssertEqual(UTType(filenameExtension: ogg.pathExtension)?.preferredMIMEType, "audio/ogg", "the upload's type, as other clients read it")

        let played = try OpusCodec.playable(ogg)
        let player = try AVAudioPlayer(contentsOf: played)
        XCTAssertEqual(player.duration, 2, accuracy: 0.1, "two seconds in, two seconds out")
    }
}
