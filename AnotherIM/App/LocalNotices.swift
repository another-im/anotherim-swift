import Foundation
import UIKit
import UserNotifications

/// The notices of the live session (anotherim-js state/notifications.ts,
/// `NotificationController.cpp`'s job). While the app is connected the
/// server sends no push, so what libtacky says deserves an alert is posted
/// here:
///
/// - `notify <Notify>`: libtacky decides it, past the read point and never
///   for a chat being looked at (`chats looking`, ChatLooking), so every one
///   is shown, the window in front too (js, as Gajim and Conversations): the
///   chat's name over the message, in a room "nick · room" as the push's.
/// - `notify <Sealed>`: a message kept sealed while the messages are closed
///   (a Mac's locked screen, a phone a push woke): who wrote and how many,
///   as a push says it, by js's rules for it (`onSealed`).
/// - `otr <Request>`: a contact asks for a secret chat. Nothing told of a secret chat names who it is with.
/// - `notify <MissedCall>`: a call nobody here answered.
///
/// A muted chat posts nothing, a mention let through its mute aside, and
/// Settings' Mute all nothing at all (js `mutes().silences`; the extension
/// shows a push silent instead only because the push promised a notice). A
/// message sent quietly or from a chat on Quiet comes without a sound unless
/// it mentions us. One notice per chat, its thread the push's
/// (`AppPushThread`): a newer message replaces it, a push of the same chat
/// takes its place (AppNoticeFold), and the chat's read point moving
/// withdraws it (ChatNotificationWithdrawal on `message <OwnRead>`, here on
/// `notify <SealedRead>`).
///
/// What the call tier's archive walk tells (libtacky 1.5: a `<Sealed>` for
/// each message it seals, between `message <CatchupStarted>` and
/// `<CatchupDone>` with no chat) is kept until the walk ends: a later page
/// may show the chat read on another device, and a message a push named
/// already, whose notice is still up, is left to that notice.
///
/// A message is rung for once. When the messages open and an account reads
/// its archive, libtacky tells of every message still unread, up to ten a
/// chat and all at once, and most of them a push or a sealed notice told of
/// while the app was away. So what `<Notify>` tells is gathered for a
/// moment (`burst`) and each chat gets one notice, its newest message's;
/// it rings only for a message nothing told of yet (`AppToldMirror`, and
/// the notices still up), one sound for all the chats of a burst; and a
/// chat whose every message was told, with no notice of it left up, is told
/// nothing more.
@MainActor
final class LocalNotices {
    /// What a chat is called and how it alerts, from its list row.
    struct Chat: Equatable {
        let name: String
        let isRoom: Bool
        let kind: String
        let quiet: Bool
        /// our nick in a room, from its bookmark
        let nick: String
        /// a secret chat its peer asked for, not answered yet
        var isAsking = false
    }

    /// The notices go through here: the system's, or a test's.
    var center: any LocalNoticeCenter = SystemNoticeCenter()
    /// The mute list as the app keeps it for the extension.
    var mutes: () -> AppMuteMirror = { AppMuteMirror.load() }
    /// Whether a room message's sender is hidden there (`ChatHiddenSenders.hidesSender`).
    var hides: @MainActor (_ account: String, _ room: String, _ nick: String, _ occupantID: String) async -> Bool = { _, _, _, _ in false }
    /// Whether a message into a room's private chat `room@service/nick` is from someone blocked (`PrivateChatBlock.blocks`).
    var blocks: @MainActor (_ account: String, _ chat: String, _ occupantID: String) async -> Bool = { _, _, _ in false }
    /// Where what was told is kept (`AppToldMirror`): in memory unless the app says the files.
    var keeper = ToldKeeper.memory {
        didSet { toldHere = keeper.load() }
    }

    /// How long what libtacky tells (`<Notify>`, and `<Sealed>` outside a walk) is gathered before it is shown,
    /// counted from the last of it: a catch-up's messages of a chat come in one go, a room's history at a join
    /// and what a server had queued one after another. Zero shows each as it comes.
    var burst: Duration = .milliseconds(300)
    /// the longest a burst is gathered, from its first message, however many follow
    var burstLimit: Duration = .milliseconds(1500)
    /// when the burst at hand is due, and when it began
    private var heldUntil: ContinuousClock.Instant?
    private var heldSince: ContinuousClock.Instant?

    private var chats: [String: [String: Chat]] = [:]
    /// per thread, the messages a sealed notice counted since the chat was last read
    private var sealed: [String: Int] = [:]
    /// the occupant ids messages came with, which their notices do not name (js `#seen`), by `messageKey`
    private var occupantIDs: [String: String] = [:]
    /// per account, when a message of its was last judged here: told, left out for its mute, or read on another device
    private var judged: [String: ContinuousClock.Instant] = [:]
    /// the accounts online now, and per account when its session last came online
    private var online: Set<String> = []
    private var onlineSince: [String: Date] = [:]
    /// the accounts whose archive walk runs
    private var walking: Set<String> = []
    /// per thread, the notice a walk owes the chat once it ends
    private var walked: [String: Walked] = [:]
    /// per thread, what a burst of `<Notify>` owes the chat
    private var held: [String: Burst] = [:]
    /// per thread, up to when it was last read, for a burst that is being told
    private var readUpTo: [String: Date] = [:]
    private var holdTask: Task<Void, Never>?
    /// what this app's notices told of
    private var toldHere = AppToldMirror()

    private struct Walked {
        let notice: LocalNotice
        let account: String
        /// the newest message's archive stamp
        let at: Date
    }

    /// One message `<Notify>` told of.
    private struct Told {
        /// its stamp
        let at: Date?
        let ids: [String]
        let sound: Bool
        /// news whenever it comes: a correction of a message told long ago
        let isNews: Bool
        /// told by the call tier (`<Sealed>`): its notice names a count, never the words
        var isSealed = false
    }

    private struct Burst {
        /// the newest message's notice
        var notice: LocalNotice
        let account: String
        var newest: Date?
        var messages: [Told] = []
        /// the notice is a sealed one: it has nothing to add to a notice that told of the same messages
        var isSealed = false
    }

    /// How much later than a message a push's notice may say it came and still be about it: the walk's stamps are
    /// the server's, brought to this clock.
    static let pushLead: TimeInterval = 10
    var now: () -> ContinuousClock.Instant = { .now }
    private var eventsTask: Task<Void, Never>?
    private let logger = AppLogger()

    deinit {
        eventsTask?.cancel()
        holdTask?.cancel()
    }

    func start(runtime: XMPPRuntime) {
        guard eventsTask == nil else { return }
        eventsTask = Task { @MainActor [weak self] in
            let events = await runtime.events(where: LocalNotices.wants)
            for await event in events {
                guard let self else { return }
                await handle(event)
            }
        }
    }

    nonisolated static func wants(_ event: XMPPEvent) -> Bool {
        switch event.kind {
        case .notify, .notifySealed, .notifySealedRead, .notifyMissedCall, .messageOwnRead, .otrRequest:
            return true

        case .chatListItem, .chatListRemove, .accountRemoved, .storageDestroyed, .connectionState:
            return true

        case .messageCatchupStarted(let jid), .messageCatchupDone(let jid, _):
            return jid.isEmpty

        case .messageNew(_, let message):
            return !message.isOutgoing && !message.occupantID.isEmpty

        default:
            return false
        }
    }

    func handle(_ event: XMPPEvent) async {
        switch event.kind {
        case .notify(let notify):
            await post(notify)

        case .messageNew(let jid, let message):
            // a notice comes right after its message: only the latest are kept
            if occupantIDs.count >= 500 { occupantIDs = [:] }
            occupantIDs[Self.messageKey(event.account?.rawValue ?? "", jid, message.timestamp)] = message.occupantID

        case .notifySealed(let sealed):
            await post(sealed)

        case .notifyMissedCall(let call):
            await post(call)

        case .otrRequest(let jid, _):
            if let account = event.account { await postRequest(account: account.rawValue, jid: jid) }

        case .notifySealedRead(let chat):
            guard let account = event.account else { return }
            judged[Self.key(account.rawValue)] = now()
            let jid = ChatEntry.stripJoin(chat)
            let thread = AppPushThread.identifier(account: account.rawValue, chat: jid, isPrivate: isPrivate(jid, account: account.rawValue))
            // the call tier names a private message read elsewhere by its room alone: what it told of the room's people goes too
            for told in [thread] + sealed.keys.filter({ $0.hasPrefix(thread + "/") }) { await withdraw(told) }

        case .messageOwnRead(let jid, let timestamp):
            // the notices go with the list's withdrawal; the count starts over. what came after the read point is still told
            guard let account = event.account else { return }
            let chat = ChatEntry.stripJoin(jid)
            let thread = AppPushThread.identifier(account: account.rawValue, chat: chat, isPrivate: isPrivate(chat, account: account.rawValue))
            let read = timestamp > 0 ? Self.date(microseconds: timestamp) : .distantFuture
            readUpTo[thread] = read
            sealed[thread] = nil
            if let entry = walked[thread], entry.at <= read { walked[thread] = nil }
            held[thread]?.messages.removeAll { ($0.at ?? .distantPast) <= read }
            if held[thread]?.messages.isEmpty == true { held[thread] = nil }

        case .chatListItem(let entry):
            guard let account = event.account else { return }
            let asked = chat(account: account.rawValue, jid: entry.jid)?.isAsking == true
            note(account: account, entry: entry)
            // answered here, or given up: the question is no more
            if asked, chat(account: account.rawValue, jid: entry.jid)?.isAsking != true { await withdraw(Self.secretThread(account.rawValue, entry.jid)) }

        case .chatListRemove(let jid):
            guard let account = event.account else { return }
            let gone = chats[Self.key(account.rawValue), default: [:]].removeValue(forKey: AppPushThread.chatJID(ChatEntry.stripJoin(jid)))
            if gone?.kind == "secret" { await withdraw(Self.secretThread(account.rawValue, jid)) }

        case .messageCatchupStarted:
            if let account = event.account { walking.insert(Self.key(account.rawValue)) }

        case .connectionState(let state) where state.permitsOnlineActions:
            // said again by a pull too: only the first is when it came
            guard let account = event.account, online.insert(Self.key(account.rawValue)).inserted else { return }
            onlineSince[Self.key(account.rawValue)] = Date()

        case .messageCatchupDone, .connectionState:
            // a walk a drop cut off says no more: what it told is told now
            guard let account = event.account else { return }
            if case .connectionState = event.kind { online.remove(Self.key(account.rawValue)) }
            guard walking.remove(Self.key(account.rawValue)) != nil else { return }
            await tellWalked(account: account.rawValue)

        case .accountRemoved:
            if let account = event.account {
                chats[Self.key(account.rawValue)] = nil
                judged[Self.key(account.rawValue)] = nil
                online.remove(Self.key(account.rawValue))
                onlineSince[Self.key(account.rawValue)] = nil
                walking.remove(Self.key(account.rawValue))
                walked = walked.filter { Self.key($0.value.account) != Self.key(account.rawValue) }
                held = held.filter { Self.key($0.value.account) != Self.key(account.rawValue) }
                toldHere.forget(account: account.rawValue)
                keepTold()
                keeper.forgetPushed(account.rawValue)
            }

        case .storageDestroyed:
            chats = [:]
            sealed = [:]
            occupantIDs = [:]
            readUpTo = [:]
            judged = [:]
            online = []
            onlineSince = [:]
            walking = []
            walked = [:]
            held = [:]
            toldHere = AppToldMirror()
            keeper.erase()

        default:
            break
        }
    }

    /// Whether a message of the account was judged within `window`: a push that names no chat and comes this soon
    /// after is taken to be about it (`AppEnvironment.catchUpForPush`).
    func judgedLately(account: String, within window: Duration = PushWake.trail) -> Bool {
        guard let at = judged[Self.key(account)] else { return false }
        return now() - at <= window
    }

    /// A whole chat list, as read (`chatlist get`).
    func note(account: BareJID, entries: [ChatEntry]) {
        var rows: [String: Chat] = [:]
        for entry in entries { rows[AppPushThread.chatJID(entry.bareJID)] = Self.chat(account: account, entry: entry) }
        chats[Self.key(account.rawValue)] = rows
    }

    private func note(account: BareJID, entry: ChatEntry) {
        chats[Self.key(account.rawValue), default: [:]][AppPushThread.chatJID(entry.bareJID)] = Self.chat(account: account, entry: entry)
    }

    private static func chat(account: BareJID, entry: ChatEntry) -> Chat {
        let item = ChatListItem(owner: account, entry: entry)
        // a name its person chose and nobody vouched for comes with the address (js stranger-name.ts)
        let name = entry.strangerAddress.map { "\(item.displayName) (\($0))" } ?? item.displayName
        return Chat(name: name, isRoom: entry.isRoom, kind: entry.kind, quiet: entry.quiet, nick: entry.raw["nick"].stringValue, isAsking: entry.isAskingSecret)
    }

    private func chat(account: String, jid: String) -> Chat? {
        chats[Self.key(account)]?[AppPushThread.chatJID(jid)]
    }

    /// whether `jid` is a room's occupant, by the list's room, else the mute mirror's, or a secret chat
    private func isPrivate(_ jid: String, account: String) -> Bool {
        isSecret(jid, account: account) || AppPushThread.isPrivate(jid) { chat(account: account, jid: $0)?.isRoom ?? mutes().isRoom($0) }
    }

    private func isSecret(_ jid: String, account: String) -> Bool {
        chat(account: account, jid: jid)?.kind == "secret"
    }

    private static func secretThread(_ account: String, _ jid: String) -> String {
        AppPushThread.identifier(account: account, chat: jid, isPrivate: true)
    }

    /// by the room, not the chat: a nick change moves a private message to another address before its notice, which
    /// comes without `message_id` then
    private static func messageKey(_ account: String, _ jid: String, _ timestamp: Int64) -> String {
        "\(key(account))|\(key(RoomAddress.room(jid)))|\(timestamp)"
    }

    private static func key(_ jid: String) -> String {
        jid.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    // MARK: What is told

    private func post(_ event: TackyTypes.NotifyNotifyEvent) async {
        guard let raw = event.jid, !raw.isEmpty, !event.acc.isEmpty else { return }
        let account = event.acc
        judged[Self.key(account)] = now()
        // a room's private message, `room@service/nick`, has a thread of its own
        let jid = ChatEntry.stripJoin(raw)
        let bare = AppPushThread.bareJID(jid)
        let mention = event.mention ?? false
        let mirror = mutes()
        if mirror.isAllMuted() { return }
        // by the chat's own mute: a private message's, not its room's (js keys it by its full JID)
        if mirror.isMuted(account: account, jid: jid), !(mention && mirror.letsMentionsThrough(account: account, jid: jid)) { return }
        let row = chat(account: account, jid: jid) ?? chat(account: account, jid: bare)
        let nick = (event.nick ?? "").withoutInvisibleControls.trimmingCharacters(in: .whitespacesAndNewlines)
        let inRoom = raw.hasSuffix("?join") || (chat(account: account, jid: bare)?.isRoom ?? mirror.isRoom(bare))
        let occupantID = event.timestamp.flatMap { occupantIDs[Self.messageKey(account, jid, Int64($0))] } ?? ""
        // someone hidden in the room: no notice, a mention neither (js `fromHidden`)
        if inRoom, !jid.contains("/"), !nick.isEmpty, await hides(account, bare, nick, occupantID) { return }
        if inRoom, jid.contains("/"), await blocks(account, jid, occupantID) { return }
        let isSecret = isSecret(jid, account: account)
        let title: String
        if isSecret {
            title = SecretWords.title
        } else if inRoom {
            let room = chat(account: account, jid: bare)?.name ?? Self.localPart(bare)
            title = nick.isEmpty ? room : "\(nick) · \(room)"
        } else {
            title = row?.name ?? (nick.isEmpty ? Self.localPart(bare) : "\(nick) (\(bare))")
        }
        // a Telegram secret chat's words stay on the device that owns it
        let text = row?.kind == "mtproto" ? "" : (event.body ?? "").withoutInvisibleControls
        let words: String
        if isSecret {
            words = Self.secretBody
        } else if !(event.unreadable ?? "").isEmpty {
            // an OMEMO message this device has no key for or could not open (libtacky 1.5 tells of one, once a chat
            // until it is read): its body is libtacky's placeholder, in English
            words = String(localized: "Notice.unreadable", defaultValue: "Encrypted message this device can't read")
        } else if event.spoiler ?? false {
            // libtacky's body is a spoiler's hint, else the word "Spoiler", never its words (js notifications.ts)
            words = ChatMessagePreview.spoilerWord(text == "Spoiler" ? "" : text)
        } else {
            words = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? AppPushTitle.body(count: 1) : text
        }
        // no new message: one read already that a correction made unread again, told without a sound
        let edited = event.edited ?? false
        let body = edited ? String(localized: "Notice.edited", defaultValue: "Edited: \(words)") : words
        let quiet = edited || (event.silent ?? false) || ((event.quiet ?? false) && !mention)
        let thread = AppPushThread.identifier(account: account, chat: jid, isPrivate: isSecret || (inRoom && jid.contains("/")))
        let notice = LocalNotice(
            identifier: LocalNotice.identifier(thread: thread),
            thread: thread,
            title: title,
            body: body,
            sound: !quiet,
            ids: [event.id, event.serverId].compactMap { $0 }.filter { !$0.isEmpty }
        )
        let at = event.timestamp.map(Self.date(microseconds:))
        await hold(notice, account: account, told: Told(at: at, ids: notice.ids, sound: notice.sound, isNews: edited))
    }

    /// js `onSealed`: a room alerts only where it is on every message, or,
    /// since libtacky 1.5 says so (`mention`), for a message that names us
    /// where its mute lets mentions through; a muted chat never, a room's
    /// private message unless the room is silenced; our own message in a
    /// room, written on another device, is the room read. A message this
    /// device has no key for is counted without a second alert (`quiet`).
    private func post(_ event: TackyTypes.NotifySealedEvent) async {
        let account = event.acc
        let bare = AppPushThread.bareJID(ChatEntry.stripJoin(event.chat))
        guard !account.isEmpty, !bare.isEmpty else { return }
        judged[Self.key(account)] = now()
        if event.kind == "secret" {
            let mirror = mutes()
            if mirror.isAllMuted() || mirror.isMuted(account: account, jid: event.chat) { return }
            let ids = [event.id, event.serverId].compactMap { $0 }.filter { !$0.isEmpty }
            return await deliverSecret(account: account, jid: event.chat, body: Self.secretBody, sound: !event.silent, ids: ids)
        }
        let nick = (event.nick ?? "").withoutInvisibleControls.trimmingCharacters(in: .whitespacesAndNewlines)
        // a private message's thread is its own, room/nick, as the call tier may name it bare (js `onSealed`)
        // and by the nick as sent, not as shown
        let thread = event.kind == "pm" && !nick.isEmpty
            ? AppPushThread.identifier(account: account, chat: "\(bare)/\(event.nick ?? "")", isPrivate: true)
            : AppPushThread.identifier(account: account, chat: bare)
        let row = chat(account: account, jid: bare)
        let mirror = mutes()
        if event.kind == "groupchat", let row, !row.nick.isEmpty, nick == row.nick {
            await withdraw(thread)
            return
        }
        if mirror.isAllMuted() { return }
        let muted = mirror.isMuted(account: account, jid: bare)
        switch event.kind {
        case "groupchat":
            // by the mirror where the list has not been read yet: a wake finds the app just started
            guard row?.isRoom ?? mirror.isRoom(bare) else { return }
            if muted, !(event.mention == true && mirror.letsMentionsThrough(account: account, jid: bare)) { return }

        case "pm":
            if muted, !mirror.letsMentionsThrough(account: account, jid: bare) { return }

        default:
            if muted { return }
        }
        let count = sealed[thread, default: 0] + 1
        sealed[thread] = count
        let title: String
        if event.kind == "chat" {
            // the name the message gives its sender, as a gateway names its contacts: nobody vouched for it, so it
            // comes with the address, as a stranger's does (`chat(account:entry:)`)
            let said = (event.name ?? "").withoutInvisibleControls.trimmingCharacters(in: .whitespacesAndNewlines)
            title = row?.name ?? (said.isEmpty ? Self.localPart(bare) : "\(said) (\(bare))")
        } else {
            let room = row?.name ?? Self.localPart(bare)
            title = nick.isEmpty ? room : "\(nick) · \(room)"
        }
        let notice = LocalNotice(
            identifier: LocalNotice.identifier(thread: thread),
            thread: thread,
            title: title,
            body: AppPushTitle.body(count: count),
            sound: !event.silent && event.quiet != true && (row?.quiet != true || event.mention == true),
            ids: [event.id, event.serverId].compactMap { $0 }.filter { !$0.isEmpty }
        )
        let at = Self.date(microseconds: event.timestamp)
        if walking.contains(Self.key(account)) {
            let rings = notice.sound || walked[thread]?.notice.sound == true
            var kept = notice
            kept.sound = rings
            walked[thread] = Walked(notice: kept, account: account, at: at)
            return
        }
        // outside a walk too what a server had queued comes at once, several a chat, and a push may have told of
        // it: gathered and judged as `<Notify>` is
        await hold(notice, account: account, told: Told(at: at, ids: notice.ids, sound: notice.sound, isNews: false, isSealed: true))
    }
}

// MARK: How it is told

extension LocalNotices {
    /// js `onSecretRequest`: a contact muted asks without a notice
    private func postRequest(account: String, jid: String) async {
        let mirror = mutes()
        if mirror.isAllMuted() || mirror.isMuted(account: account, jid: jid) || mirror.isMuted(account: account, jid: AppPushThread.bareJID(jid)) { return }
        let body = String(localized: "SecretChat.notice.request", defaultValue: "Someone asks for a secret chat")
        await deliverSecret(account: account, jid: jid, body: body, sound: true, ids: [])
    }

    /// a secret chat known only by its address: the lock may be closed over its row, or the row still on its way
    private func deliverSecret(account: String, jid: String, body: String, sound: Bool, ids: [String]) async {
        let thread = Self.secretThread(account, jid)
        await deliver(LocalNotice(
            identifier: LocalNotice.identifier(thread: thread), thread: thread, title: SecretWords.title, body: body, sound: sound, ids: ids
        ), account: account)
    }

    private static var secretBody: String {
        String(localized: "SecretChat.notice.message", defaultValue: "Secret message")
    }

    /// By the chat's mute like a message (HANDBOOK notify <MissedCall>), a notice of its own in the chat's thread.
    private func post(_ event: TackyTypes.NotifyMissedCallEvent) async {
        let nick = (event.nick ?? "").withoutInvisibleControls.trimmingCharacters(in: .whitespacesAndNewlines)
        let bare = AppPushThread.bareJID(event.jid)
        await tellMissedCall(
            account: event.acc, jid: bare, sid: event.sid, video: event.video, name: nick.isEmpty ? "" : "\(nick) (\(bare))"
        )
    }

    /// A call that rang on this device and that nobody answered, as CallsModel saw it end. libtacky tells of a
    /// missed call from an account's full session alone (`notify <MissedCall>`), so one that rang while the
    /// messages were closed, the phone locked, left nothing behind. Told here by the same rule and under the same
    /// identifier, once: whichever of the two comes second finds it told.
    func missedCall(account: String, jid: String, sid: String, video: Bool, name: String) async {
        let said = name.withoutInvisibleControls.trimmingCharacters(in: .whitespacesAndNewlines)
        await tellMissedCall(account: account, jid: AppPushThread.bareJID(jid), sid: sid, video: video, name: said)
    }

    /// A "Missed call" someone else left for the call (the call-end push's, `AppPushCallNotice.withdraw`).
    func missedCallTold(_ identifier: String) {
        toldHere.noteCall(identifier, at: Date())
        keepTold()
    }

    /// `name`: what to call the caller where the chat list has no row for them (the messages closed), "" for none.
    private func tellMissedCall(account: String, jid bare: String, sid: String, video: Bool, name: String) async {
        guard !account.isEmpty, !bare.isEmpty, !sid.isEmpty else { return }
        let thread = AppPushThread.identifier(account: account, chat: bare)
        let identifier = LocalNotice.identifier(missedCall: sid, thread: thread)
        // noted before anything is awaited: the session's word of the same call may be the next event
        guard !toldHere.toldCall(identifier) else { return }
        toldHere.noteCall(identifier, at: Date())
        keepTold()
        let mirror = mutes()
        if mirror.isAllMuted() || mirror.isMuted(account: account, jid: bare) { return }
        // left by the call-end push of a server that sends one, the app not running then
        if await center.delivered().contains(where: { $0.identifier == identifier }) { return }
        let title = chat(account: account, jid: bare)?.name ?? (name.isEmpty ? Self.localPart(bare) : name)
        await deliver(LocalNotice(
            identifier: identifier,
            thread: thread,
            title: title,
            body: video
                ? String(localized: "Calls.row.missedVideo", defaultValue: "Missed video call")
                : String(localized: "Calls.log.missed", defaultValue: "Missed call"),
            sound: true,
            ids: [],
            folds: false
        ), account: account)
    }

    /// The walk of `account` is over: one notice for each chat it told of that was not read since. A chat whose
    /// push's notice is up and no older than the walk's newest message of it keeps that notice: the server counted
    /// the message there, under the name the roster gives, and it rang then.
    private func tellWalked(account: String) async {
        let key = Self.key(account)
        let owed = walked.filter { Self.key($0.value.account) == key }.sorted { $0.value.at < $1.value.at }
        guard !owed.isEmpty else { return }
        let delivered = await center.delivered()
        let pushed = keeper.pushed()
        for (thread, entry) in owed {
            // read meanwhile, on the way through the chats before it
            guard walked[thread] != nil else { continue }
            walked[thread] = nil
            var notice = entry.notice
            if toldHere.told(thread).map({ entry.at <= $0 }) == true { notice.sound = false }
            if isTold(thread, account: entry.account, at: entry.at, ids: [], sound: notice.sound, delivered: delivered, pushed: pushed, here: false) { continue }
            await deliver(notice, account: entry.account, at: entry.at)
        }
    }

    /// Whether the message of `thread` stamped `at` was told of: by a notice still up that names it (`ids`) or
    /// that a push brought no earlier than it, by a push since, whose notice may be gone (the extension notes when
    /// it showed one), or (`here`) by a notice of this app's. A push's time is this clock's and a message's stamp
    /// the server's, hence `pushLead`. For a message that rings (`sound`) a push without a sound does not count: the
    /// server could not see that an encrypted one names us.
    private func isTold(
        _ thread: String, account: String, at: Date?, ids: [String], sound: Bool,
        delivered: [AppNoticeFold.Delivered], pushed: AppToldMirror, here: Bool = true
    ) -> Bool {
        let delivered = sound && pushed.isSilent(thread) ? delivered.filter(\.isLocal) : delivered
        let wanted = Set(ids.filter { !$0.isEmpty })
        if !wanted.isEmpty, delivered.contains(where: { $0.thread == thread && !wanted.isDisjoint(with: $0.ids) }) { return true }
        guard let at else { return false }
        if here, let told = toldHere.told(thread), at <= told { return true }
        if let told = sound ? pushed.rang(thread) : pushed.told(thread), isAbout(at, push: told, account: account) { return true }
        return delivered.contains { shown in
            guard shown.thread == thread, !shown.isLocal, let date = shown.date else { return false }
            return isAbout(at, push: date, account: account)
        }
    }

    /// a session online gets its messages itself: a push from before it came online is about none stamped since
    private func isAbout(_ message: Date, push: Date, account: String) -> Bool {
        if let since = onlineSince[Self.key(account)], push < since, message > since { return false }
        return push.timeIntervalSince(message) >= -Self.pushLead
    }

    // MARK: A burst

    private func hold(_ notice: LocalNotice, account: String, told: Told) async {
        var entry = held[notice.thread] ?? Burst(notice: notice, account: account, newest: told.at)
        entry.messages.append(told)
        // the words are the newest message's; a catch-up tells oldest first, a correction of an older one comes last
        if entry.messages.count == 1 || told.at.map({ $0 >= entry.newest ?? .distantPast }) != false {
            entry.notice = notice
            entry.newest = told.at ?? entry.newest
            entry.isSealed = told.isSealed
        }
        held[notice.thread] = entry
        guard burst > .zero else { return await tellHeld() }
        // from the last message, and no longer than the limit from the first
        let clock = ContinuousClock.now
        let since = heldSince ?? clock
        heldSince = since
        heldUntil = min(clock + burst, since + burstLimit)
        guard holdTask == nil else { return }
        // a wake's last message must not wait for the next time iOS lets the app run
        let running = UIApplication.shared.beginBackgroundTask(withName: "notices")
        holdTask = Task { @MainActor [weak self] in
            defer { UIApplication.shared.endBackgroundTask(running) }
            while let due = self?.heldUntil, due > .now {
                do { try await Task.sleep(until: due, clock: .continuous) } catch { return }
            }
            await self?.tellHeld()
        }
    }

    private struct Telling {
        let burst: Burst
        let rings: Bool
        let isRepeat: Bool
    }

    /// The burst is over: each chat it told of gets its notice.
    func tellHeld() async {
        holdTask = nil
        heldUntil = nil
        heldSince = nil
        guard !held.isEmpty else { return }
        let delivered = await center.delivered()
        let pushed = keeper.pushed()
        // taken after the wait: a chat read meanwhile has left
        let due = held.sorted { ($0.value.newest ?? .distantPast) < ($1.value.newest ?? .distantPast) }
        held = [:]
        var telling: [Telling] = []
        for (thread, entry) in due {
            let fresh = entry.messages.filter { $0.isNews || !isTold(thread, account: entry.account, at: $0.at, ids: $0.ids, sound: $0.sound, delivered: delivered, pushed: pushed) }
            // told and put away since: nothing more to say. told and still up: the same notice by name, which a
            // sealed notice does not have, so the one that told stays
            if fresh.isEmpty, entry.isSealed || !delivered.contains(where: { $0.thread == thread }) { continue }
            telling.append(Telling(burst: entry, rings: fresh.contains(where: \.sound), isRepeat: fresh.isEmpty))
        }
        // one sound for all the chats of a burst, at the newest
        let ringer = telling.lastIndex(where: \.rings)
        let before = readUpTo
        for (index, entry) in telling.enumerated() {
            var notice = entry.burst.notice
            // read meanwhile, on the way through the chats before it
            if let read = readUpTo[notice.thread], read != before[notice.thread], entry.burst.newest ?? .distantPast <= read { continue }
            notice.sound = index == ringer
            notice.isRepeat = entry.isRepeat
            await deliver(notice, account: entry.burst.account, at: entry.burst.newest)
        }
    }

    /// The chat was read: its notices go (ChatNotificationWithdrawal's rule) and the count starts over.
    private func withdraw(_ thread: String) async {
        readUpTo[thread] = Date()
        sealed[thread] = nil
        walked[thread] = nil
        held[thread] = nil
        let delivered = await center.delivered().map { (identifier: $0.identifier, thread: $0.thread) }
        let withdrawn = ChatNotificationWithdrawal.identifiers(in: thread, of: delivered)
        if !withdrawn.isEmpty { center.remove(withdrawn) }
    }

    /// AppNoticeFold: the chat's other notices give way, and a message told
    /// of already (by a push that rang) is shown again without a sound.
    /// The account's push that named no chat gives way to any notice that does.
    /// `at`: the stamp of the message told of, kept so it is rung for once (`AppToldMirror`).
    private func deliver(_ notice: LocalNotice, account: String, at: Date? = nil) async {
        var notice = notice
        if let at, toldHere.note(notice.thread, at: at) { keepTold() }
        let senderless = await center.delivered().filter { $0.thread == AppPushThread.senderless(account: account) }
        if !senderless.isEmpty { center.remove(senderless.map(\.identifier)) }
        if notice.folds {
            let decision = AppNoticeFold.fold(
                thread: notice.thread, ids: notice.ids, keep: notice.identifier, delivered: await center.delivered()
            )
            if let told = decision.told, told.isLocal || !keeper.pushed().isSilent(notice.thread) { notice.sound = false }
            if !decision.remove.isEmpty { center.remove(decision.remove) }
        }
        logger.log("[notify]", .trace, "local notice", ["thread": notice.thread, "sound": notice.sound ? "1" : "0"])
        await center.post(notice)
    }

    /// The store is gone: no list is left of the chats that were told of.
    func forgetTold() {
        held = [:]
        toldHere = AppToldMirror()
        keeper.erase()
    }

    private func keepTold() {
        toldHere.prune(now: Date())
        keeper.save(toldHere)
    }

    private static func date(microseconds: some BinaryInteger) -> Date {
        Date(timeIntervalSince1970: Double(microseconds) / 1_000_000)
    }

    private static func localPart(_ jid: String) -> String {
        jid.split(separator: "@", maxSplits: 1).first.map(String.init) ?? jid
    }
}

/// Where LocalNotices reads and keeps what was told of (`AppToldMirror`).
struct ToldKeeper {
    /// what the notification service extension noted of the pushes it showed
    var pushed: @MainActor () -> AppToldMirror
    var load: @MainActor () -> AppToldMirror
    var save: @MainActor (AppToldMirror) -> Void
    /// an account removed: its chats go from the extension's note too
    var forgetPushed: @MainActor (_ account: String) -> Void
    var erase: @MainActor () -> Void

    /// nothing outlives the process: the tests', and a preview's
    static let memory = ToldKeeper(pushed: { AppToldMirror() }, load: { AppToldMirror() }, save: { _ in }, forgetPushed: { _ in }, erase: {})

    /// the two files in the app-group container
    static let files = ToldKeeper(
        pushed: { AppToldMirror.load(.push) },
        load: { AppToldMirror.load(.app) },
        save: { try? $0.save(.app) },
        forgetPushed: { account in
            var pushed = AppToldMirror.load(.push)
            pushed.forget(account: account)
            try? pushed.save(.push)
        },
        erase: { AppToldMirror.erase() }
    )
}

/// One notice as LocalNotices posts it.
struct LocalNotice: Equatable, Sendable {
    let identifier: String
    let thread: String
    let title: String
    let body: String
    var sound: Bool
    /// the message's ids (AppNoticeFold)
    let ids: [String]
    /// whether the chat's other notices give way to it (not a missed call's)
    var folds = true
    /// it only puts a name to what was told already: no banner over the app in front
    var isRepeat = false

    /// One per chat, so a newer message replaces the one before.
    static func identifier(thread: String) -> String {
        "local|" + thread
    }

    /// one per call: the caller chooses the sid, so it names a call of this account and chat alone
    static func identifier(missedCall sid: String, thread: String) -> String {
        "call|\(thread)|\(sid)"
    }
}

/// Where the notices go: the system's notification center, or a test's.
@MainActor
protocol LocalNoticeCenter: AnyObject {
    func post(_ notice: LocalNotice) async
    func delivered() async -> [AppNoticeFold.Delivered]
    func remove(_ identifiers: [String])
}

@MainActor
final class SystemNoticeCenter: LocalNoticeCenter {
    private let logger = AppLogger()

    func post(_ notice: LocalNotice) async {
        let content = UNMutableNotificationContent()
        content.title = notice.title
        content.body = notice.body
        content.threadIdentifier = notice.thread
        content.userInfo = [AppNoticeFold.localKey: true, AppNoticeFold.idsKey: notice.ids]
        if notice.isRepeat { content.userInfo[AppNoticeFold.repeatKey] = true }
        if notice.sound {
            content.sound = .default
        } else {
            content.interruptionLevel = .passive
        }
        do {
            try await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: notice.identifier, content: content, trigger: nil))
        } catch {
            logger.log("[notify]", .warn, "local notice not posted", error: error)
        }
    }

    func delivered() async -> [AppNoticeFold.Delivered] {
        await UNUserNotificationCenter.current().deliveredNotifications().map {
            AppNoticeFold.Delivered(
                identifier: $0.request.identifier,
                thread: $0.request.content.threadIdentifier,
                userInfo: $0.request.content.userInfo,
                title: $0.request.content.title,
                body: $0.request.content.body,
                date: $0.date
            )
        }
    }

    func remove(_ identifiers: [String]) {
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: identifiers)
    }
}
