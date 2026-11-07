import Foundation

/// Ogg Opus (RFC 7845), what a voice note is elsewhere: Conversations
/// records it and Telegram takes nothing else as one. Only the framing:
/// the Opus packets come from and go to the system's codec.
public enum OggOpus {
    /// The packets laid in Ogg pages: the ID header, the comment header,
    /// then the audio, each page's granule position counted from the
    /// packets' own TOC bytes (RFC 6716 §3.1). Mono, 48 kHz.
    public static func file(packets: [Data], preSkip: Int, serial: UInt32 = 0x6169_6d21) -> Data {
        var out = Data()
        var sequence: UInt32 = 0
        func page(_ payloads: [Data], granule: Int64, first: Bool = false, last: Bool = false) {
            var lacing: [UInt8] = []
            for payload in payloads {
                lacing += Array(repeating: 255, count: payload.count / 255) + [UInt8(payload.count % 255)]
            }
            var header = Data("OggS".utf8)
            header.append(0)
            header.append((first ? 0x02 : 0) | (last ? 0x04 : 0))
            header.append(little: UInt64(bitPattern: granule))
            header.append(little: serial)
            header.append(little: sequence)
            header.append(little: UInt32(0))
            header.append(UInt8(lacing.count))
            header.append(contentsOf: lacing)
            var whole = header + payloads.reduce(Data(), +)
            let crc = crc32(whole)
            whole.replaceSubrange(22 ..< 26, with: withUnsafeBytes(of: crc.littleEndian) { Data($0) })
            out.append(whole)
            sequence += 1
        }
        var head = Data("OpusHead".utf8)
        head.append(1)
        head.append(1)
        head.append(little: UInt16(preSkip))
        head.append(little: UInt32(48000))
        head.append(little: UInt16(0))
        head.append(0)
        page([head], granule: 0, first: true)
        var tags = Data("OpusTags".utf8)
        let vendor = Data("another.im".utf8)
        tags.append(little: UInt32(vendor.count))
        tags.append(vendor)
        tags.append(little: UInt32(0))
        page([tags], granule: 0)
        // About a second of packets to a page, under the 255 lacing values a page holds.
        var granule = Int64(0)
        var pending: [Data] = []
        var laced = 0
        for (index, packet) in packets.enumerated() {
            let needs = packet.count / 255 + 1
            if laced + needs > 255 || pending.count == 50 {
                page(pending, granule: granule)
                (pending, laced) = ([], 0)
            }
            pending.append(packet)
            laced += needs
            granule += Int64(samples(packet))
            if index == packets.count - 1 { page(pending, granule: granule, last: true) }
        }
        return out
    }

    /// The Opus packets and pre-skip of an Ogg Opus file; nil for anything else.
    public static func packets(_ data: Data) -> (packets: [Data], preSkip: Int)? {
        let bytes = [UInt8](data)
        var offset = 0
        var payloads: [Data] = []
        var partial = Data()
        while offset + 27 <= bytes.count, bytes[offset ..< offset + 4] == [0x4F, 0x67, 0x67, 0x53] {
            let count = Int(bytes[offset + 26])
            guard offset + 27 + count <= bytes.count else { return nil }
            let lacing = bytes[(offset + 27) ..< (offset + 27 + count)]
            var position = offset + 27 + count
            for value in lacing {
                guard position + Int(value) <= bytes.count else { return nil }
                partial.append(contentsOf: bytes[position ..< position + Int(value)])
                position += Int(value)
                if value < 255 {
                    payloads.append(partial)
                    partial = Data()
                }
            }
            offset = position
        }
        guard payloads.count >= 2, payloads[0].starts(with: Data("OpusHead".utf8)), payloads[0].count >= 19 else { return nil }
        let head = [UInt8](payloads[0])
        return (Array(payloads.dropFirst(2)), Int(head[10]) | Int(head[11]) << 8)
    }

    /// Samples at 48 kHz an Opus packet holds, from its TOC byte.
    public static func samples(_ packet: Data) -> Int {
        guard let toc = packet.first else { return 0 }
        let config = Int(toc >> 3)
        let frame: Int = switch config {
        case 0 ... 11: [480, 960, 1920, 2880][config % 4]
        case 12 ... 15: [480, 960][config % 2]
        default: [120, 240, 480, 960][config % 4]
        }
        let frames: Int = switch toc & 3 {
        case 0: 1
        case 1, 2: 2
        default: packet.count > 1 ? Int(packet[packet.startIndex + 1] & 0x3F) : 0
        }
        return frame * frames
    }

    /// Ogg's CRC-32: polynomial 0x04C11DB7, not reflected, starting at 0.
    static func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0
        for byte in data {
            crc ^= UInt32(byte) << 24
            for _ in 0 ..< 8 { crc = crc & 0x8000_0000 != 0 ? (crc << 1) ^ 0x04C1_1DB7 : crc << 1 }
        }
        return crc
    }
}

private extension Data {
    mutating func append<T: FixedWidthInteger>(little value: T) {
        Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) }
    }
}
