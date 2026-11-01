import Foundation

/// Why a new PIN will not do.
public enum PinProblem: Equatable, Sendable {
    case length, digits, predictable
}

/// What the web client's app lock (anotherim-js `state/app-lock.ts`, the Qt
/// client's `AppLock.cpp`) asks of a PIN, kept the same here: six digits, no
/// run or repeat a guesser tries first, and from the third miss in a row a
/// wait that doubles from 30 s to 15 minutes.
public enum PinPolicy {
    public static let length = 6
    public static let freeAttempts = 3
    public static let firstWait: TimeInterval = 30
    public static let maxWait: TimeInterval = 15 * 60

    /// Nil when the PIN will do (`AppLock::strengthProblem`): not all one
    /// digit, not a run up or down, which wraps (890123 too).
    public static func problem(_ pin: String) -> PinProblem? {
        guard pin.count == length else { return .length }
        let digits = pin.compactMap(\.wholeNumberValue)
        guard digits.count == length, pin.allSatisfy(\.isASCII) else { return .digits }
        let pairs = zip(digits, digits.dropFirst())
        let same = pairs.allSatisfy { $1 == $0 }
        let up = pairs.allSatisfy { $1 == ($0 + 1) % 10 }
        let down = pairs.allSatisfy { $1 == ($0 + 9) % 10 }
        return same || up || down ? .predictable : nil
    }

    /// How long to wait after this many misses in a row: none for two, 30 s
    /// after the third, doubling per miss, at most 15 minutes (`waitAfter`).
    public static func waitAfter(failures: Int) -> TimeInterval {
        guard failures >= freeAttempts else { return 0 }
        let doublings = min(failures - freeAttempts, 10)
        return min(firstWait * pow(2, Double(doublings)), maxWait)
    }
}

/// The misses in a row and when the next try is taken. The keyring has no
/// attempt counter of its own, so this is the app's, kept in its defaults,
/// which go with the app as the store does.
public struct PinAttempts {
    private static let failuresKey = "app_lock_failures"
    private static let retryAtKey = "app_lock_retry_at"

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public var failures: Int {
        defaults.integer(forKey: Self.failuresKey)
    }

    /// Seconds until the next try is taken; 0 when it is now.
    public func remainingWait(now: Date = Date()) -> TimeInterval {
        max(0, defaults.double(forKey: Self.retryAtKey) - now.timeIntervalSince1970)
    }

    public func recordFailure(now: Date = Date()) {
        let count = failures + 1
        defaults.set(count, forKey: Self.failuresKey)
        defaults.set(now.timeIntervalSince1970 + PinPolicy.waitAfter(failures: count), forKey: Self.retryAtKey)
    }

    public func recordSuccess() {
        defaults.removeObject(forKey: Self.failuresKey)
        defaults.removeObject(forKey: Self.retryAtKey)
    }
}
