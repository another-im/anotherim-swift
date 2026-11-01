import Foundation
import Observation

/// A made-up message: text, sometimes a picture of a known aspect ratio (as an
/// attachment's metadata gives it before the bytes arrive).
public struct SpikeMessage: Identifiable, Equatable, Sendable {
    public let id: Int
    public let outgoing: Bool
    public let text: String
    /// Width / height of a picture, when there is one.
    public let pictureAspect: Double?
    /// The first of a run by one author: where the name and the gap go.
    public let startsRun: Bool

    /// The same id gives the same message, so a test or a screenshot can name it.
    public static func make(_ id: Int) -> SpikeMessage {
        var rng = SplitMix64(seed: UInt64(bitPattern: Int64(id)))
        let words = Int(rng.next() % 40) + 1
        let text = (0..<words).map { _ in lorem[Int(rng.next() % UInt64(lorem.count))] }.joined(separator: " ")
        let aspect: Double? = rng.next() % 7 == 0 ? [0.75, 1, 4.0 / 3, 16.0 / 9][Int(rng.next() % 4)] : nil
        return SpikeMessage(
            id: id,
            outgoing: author(id),
            text: "#\(id) \(text)",
            pictureAspect: aspect,
            startsRun: author(id) != author(id - 1)
        )
    }

    private static func author(_ id: Int) -> Bool {
        var rng = SplitMix64(seed: UInt64(bitPattern: Int64(id / 3)))
        return rng.next() % 2 == 0
    }

    private static let lorem = "lorem ipsum dolor sit amet consectetur adipiscing elit sed do eiusmod tempor incididunt ut labore et dolore magna aliqua".split(separator: " ").map(String.init)
}

/// The window of a long history the screen holds: `total` messages exist,
/// ids 0..<total; the screen starts with the newest `page` and asks for more.
@MainActor
@Observable
public final class SpikeTranscript {
    public private(set) var messages: [SpikeMessage]
    public private(set) var total: Int
    public let page: Int

    public init(total: Int = 10_000, page: Int = 200) {
        self.total = total
        self.page = page
        messages = (max(0, total - page)..<total).map(SpikeMessage.make)
    }

    public var hasOlder: Bool { (messages.first?.id ?? 0) > 0 }

    /// Prepends up to `page` older messages; returns how many.
    @discardableResult
    public func loadOlder() -> Int {
        guard let first = messages.first?.id, first > 0 else { return 0 }
        let older = (max(0, first - page)..<first).map(SpikeMessage.make)
        messages.insert(contentsOf: older, at: 0)
        return older.count
    }

    public var hasNewer: Bool { (messages.last?.id ?? 0) < total - 1 }

    /// Appends up to `page` newer messages, after a jump left the window short
    /// of the newest; returns how many.
    @discardableResult
    public func loadNewer() -> Int {
        guard let last = messages.last?.id, last < total - 1 else { return 0 }
        let newer = (last + 1..<min(total, last + 1 + page)).map(SpikeMessage.make)
        messages.append(contentsOf: newer)
        return newer.count
    }

    /// A new message at the bottom.
    public func receive() {
        messages.append(.make(total))
        total += 1
    }

    /// The window around `id`, for a jump to a message far up.
    public func load(around id: Int) {
        guard (0..<total).contains(id) else { return }
        let low = max(0, id - page / 2)
        messages = (low..<min(total, low + page)).map(SpikeMessage.make)
    }
}

/// A seeded generator, so messages are the same on every run and platform.
struct SplitMix64 {
    private var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
