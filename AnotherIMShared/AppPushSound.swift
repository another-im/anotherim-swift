import Foundation

/// Whether a message push rings or is delivered silent (no sound, passive
/// interruption; never dropped, since the push promised a visible notice).
///
/// What the Notification Service Extension knows is the sealed summary
/// (mod_apush: `mention`, `silent`, `quiet`) and the mute mirror the app
/// writes (`AppMuteMirror`). It never sees a message's text, so it cannot
/// find a mention the server could not: in an encrypted room the mention
/// travels inside the encryption, and the push says nothing of it.
///
/// - Off (a chat muted with nothing let through) and Settings' Mute all:
///   silent, mentions included. The server, told of the mute
///   (`apushMuted`), does not push such a chat at all; this is the fallback
///   for a push that comes before it knows.
/// - Sent quietly by the sender (`silent`): silent, mentions included.
/// - A mention (`mention`): rings, in a room on Mentions only too.
/// - Quiet (`quiet`, which comes with `silent`): silent; a mention there is
///   pushed as a mention and rings.
/// - Mentions only (a room muted with mentions let through): silent unless
///   it is a mention. The server pushes only its mentions; anything else is
///   a push from before it knew.
/// - Anything else rings.
enum AppPushSound {
    static func rings(_ summary: AppPushSummary, mirror: AppMuteMirror, account: String, chat: String, at now: Date = Date()) -> Bool {
        if mirror.isAllMuted(at: now) { return false }
        if summary.isSilent || summary.isQuiet { return false }
        if mirror.isMuted(account: account, jid: chat, at: now) {
            return summary.isMention && mirror.letsMentionsThrough(account: account, jid: chat)
        }
        return true
    }
}
