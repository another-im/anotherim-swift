import Foundation

// MARK: - The PIN's rules
/// What the web client's app lock (anotherim-js `state/app-lock.ts`, the Qt
/// client's `AppLock.cpp`) asks of a PIN, kept the same here: six digits, no
/// run or repeat a guesser tries first, three misses free and then a wait
/// that doubles from 30 s to 15 minutes.
///
/// The keyring has no attempt counter of its own, so the wait is the app's:
/// kept in the app's defaults, which go with the app, as the store does.
enum AppPinPolicy {
    static let length = 6
    static let freeAttempts = 3
    static let firstWait: TimeInterval = 30
    static let maxWait: TimeInterval = 15 * 60

    private static let failuresKey = "app_lock_failures"
    private static let retryAtKey = "app_lock_retry_at"

    nonisolated(unsafe) static var defaults: UserDefaults = .standard

    // MARK: Strength

    /// Nil when the PIN will do, else why not (`AppLock::strengthProblem`):
    /// all one digit, or a run up or down, which wraps (890123 too).
    static func strengthProblem(_ pin: String) -> String? {
        guard pin.count == length else {
            return String(localized: "PinCode.strength.length", defaultValue: "The PIN must be \(length) digits long.")
        }
        let digits = pin.compactMap(\.wholeNumberValue)
        guard digits.count == length else {
            return String(localized: "PinCode.strength.digits", defaultValue: "The PIN may contain digits only.")
        }
        var same = true
        var up = true
        var down = true
        for (prev, cur) in zip(digits, digits.dropFirst()) {
            if cur != prev { same = false }
            if cur != (prev + 1) % 10 { up = false }
            if cur != (prev + 9) % 10 { down = false }
        }
        if same || up || down {
            return String(localized: "PinCode.strength.predictable", defaultValue: "Please choose a less predictable PIN.")
        }
        return nil
    }

    // MARK: Misses

    /// How long to wait after this many misses in a row: three are free,
    /// then 30 s doubling per miss, at most 15 minutes (`waitAfter`).
    static func waitAfter(failures: Int) -> TimeInterval {
        guard failures >= freeAttempts else { return 0 }
        var wait = firstWait
        var count = freeAttempts
        while count < failures, wait < maxWait {
            wait *= 2
            count += 1
        }
        return min(wait, maxWait)
    }

    static var failures: Int {
        defaults.integer(forKey: failuresKey)
    }

    /// Seconds until the next try is taken; 0 when it is now.
    static func remainingWait(now: Date = Date()) -> TimeInterval {
        let retryAt = defaults.double(forKey: retryAtKey)
        return max(0, retryAt - now.timeIntervalSince1970)
    }

    static func recordFailure(now: Date = Date()) {
        let count = failures + 1
        defaults.set(count, forKey: failuresKey)
        defaults.set(now.timeIntervalSince1970 + waitAfter(failures: count), forKey: retryAtKey)
    }

    static func recordSuccess() {
        defaults.removeObject(forKey: failuresKey)
        defaults.removeObject(forKey: retryAtKey)
    }
}
