import Foundation

/// The wait inside a background wake for a push that names no chat
/// (AppEnvironment.handleSenderlessPush): until the account is connected and
/// what it missed has come.
enum PushWake {
    /// iOS gives about half a minute from the push; the rest is for going
    /// away again. The app's start is taken off it.
    static let limit: Duration = .seconds(20)
    /// Connected and not catching up for this long: the messages a resumed
    /// session was owed come with no bracket around them.
    static let quiet: Duration = .seconds(2)
    /// How long after a message was told a push that names no chat is still
    /// taken to be about it: apushd sends the first of a burst at once and
    /// one more as its 10 s close, and that one's wake needs its own time.
    static let trail: Duration = .seconds(30)

    /// Whether the "New message" of a push that named no chat may go, once
    /// the account settled. With the messages open what is unread was told
    /// by name, or is muted. With them closed (the call tier) it goes when a
    /// message was judged just now (`judged`), or when the account's archive
    /// was walked to its end since the push (`walkedWhole`) and gave nothing
    /// to tell. That walk sees no room's message, which the server may push
    /// as well, so it counts only where no room would alert (`roomsSilent`).
    /// In doubt the notice stays: a lost message is worse than one too many.
    static func isAnswered(isOpen: Bool, judged: Bool, walkedWhole: Bool, roomsSilent: Bool) -> Bool {
        isOpen || judged || (walkedWhole && roomsSilent)
    }

    /// Whether the account settled within `limit`; false as well when
    /// `isWanted` ended it (the app came to the front).
    static func settle(
        limit: Duration = limit,
        quiet: Duration = quiet,
        step: Duration = .milliseconds(200),
        isWanted: @MainActor () -> Bool,
        isSettled: @MainActor () async -> Bool
    ) async -> Bool {
        let clock = ContinuousClock()
        let end = clock.now + limit
        var since: ContinuousClock.Instant?
        while clock.now < end, await isWanted() {
            if await isSettled() {
                let start = since ?? clock.now
                since = start
                if clock.now - start >= quiet { return true }
            } else {
                since = nil
            }
            do { try await Task.sleep(for: step) } catch { return false }
        }
        return false
    }
}
