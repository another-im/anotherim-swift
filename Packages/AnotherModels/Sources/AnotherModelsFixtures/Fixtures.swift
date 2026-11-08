import AnotherFormat
import AnotherModels
import Foundation

/// A change told to every listener: one `AsyncStream` has one, and a list
/// and its open page each listen.
public final class FixtureBroadcast<Element: Sendable>: @unchecked Sendable {
    private var listeners: [AsyncStream<Element>.Continuation] = []

    public init() {}

    public func stream() -> AsyncStream<Element> {
        AsyncStream { listeners.append($0) }
    }

    public func yield(_ element: Element) {
        listeners.forEach { $0.yield(element) }
    }
}

public extension FixtureBroadcast where Element == Void {
    func yield() { yield(()) }
}

/// Made-up data for previews, galleries and tests: the same on every run,
/// relative to a fixed `now`, covering every state a screen has to draw.
public enum Fixtures {
    /// Sunday, 1 November 2026, 12:00 UTC.
    public static let now = Date(timeIntervalSince1970: 1_793_534_400)
    public static let account = "me@example.org"

    public static let me = Sender(jid: account, name: "Me", isMe: true)
    public static let alice = Sender(jid: "alice@example.org", name: "Alice Smith")
    public static let bob = Sender(jid: "bob@example.org", name: "bob")

    static func ago(_ minutes: Double) -> Date { now.addingTimeInterval(-minutes * 60) }
    static func key(_ date: Date) -> Int64 { Int64(date.timeIntervalSince1970 * 1_000_000) }
    static func chat(_ jid: String) -> ChatID { ChatID(account: account, jid: jid) }

    /// One message of every kind, oldest first, between me and Alice.
    public static let transcript: [MessageItem] = {
        var minutes = 600.0
        func next(_ sender: Sender, _ kind: MessageItem.Kind = .text, _ body: String = "", own: String = "", build: (inout MessageItem) -> Void = { _ in }) -> MessageItem {
            minutes -= 17
            var item = MessageItem(key: key(ago(minutes)), ownID: own, sender: sender, kind: kind, body: body)
            if sender.isMe { item.delivery = .read }
            build(&item)
            return item
        }
        return [
            next(alice, .text, "Are we still on for Saturday?"),
            next(me, .text, "Yes! Leaving at 8 from the station.", own: "o1"),
            next(alice, .media, "The route", build: {
                $0.attachments = [Attachment(kind: .image, name: "route.jpg", mime: "image/jpeg", size: 812_000, aspect: 4.0 / 3)]
            }),
            next(me, .media, own: "o2", build: {
                $0.attachments = [Attachment(kind: .voice, mime: "audio/ogg", size: 48_000, duration: 14)]
            }),
            next(alice, .media, build: {
                $0.attachments = [Attachment(kind: .file, name: "Hiking route, autumn 2026.pdf", mime: "application/pdf", size: 2_481_000)]
            }),
            next(alice, .media, build: {
                $0.attachments = [
                    Attachment(kind: .image, mime: "image/jpeg", aspect: 1),
                    Attachment(kind: .video, mime: "video/mp4", aspect: 16.0 / 9, duration: 75)
                ]
            }),
            next(me, .text, "Looks great", own: "o3", build: {
                $0.reply = Reply(key: nil, author: "Alice Smith", authorJID: alice.jid, preview: MessagePreview(symbol: "photo", text: "The route"))
                $0.reactions = [Reaction(emoji: "👍", reactors: [alice.jid], mine: false)]
            }),
            next(alice, .call(CallLog(outcome: .missed, outgoing: false))),
            next(me, .call(CallLog(outcome: .ended, outgoing: true, video: true, duration: 312))),
            next(alice, .sticker(emoji: "🏔️")),
            next(alice, .location(Place(latitude: 49.1789, longitude: 18.9667, accuracy: 20, name: "Mount Ostrý", address: "Malá Fatra, Slovakia"))),
            next(alice, .contact(ContactCard(jid: "bob@x.org", name: "Bob", phones: ["+421 900 123 456"]))),
            next(alice, .poll(Poll(id: "p1", question: "Which trail on Saturday?", options: [
                Poll.Option(emoji: "1️⃣", label: "Ridge", count: 2), Poll.Option(emoji: "2️⃣", label: "Valley", count: 1)
            ], total: 3))),
            next(alice, .text, "Forwarding the weather", build: { $0.forward = Forward(author: "Weather bot", date: ago(300)) }),
            next(alice, .unreadable(count: 3), build: { $0.encryption = .unreadable }),
            next(alice, .retracted),
            next(me, .text, "Edited: see you at 8:15", own: "o4", build: { $0.edited = true; $0.encryption = .omemo }),
            next(me, .text, "On my way", own: "o5", build: { $0.delivery = .delivered }),
            next(me, .text, "Bringing coffee", own: "o6", build: { $0.delivery = .sent }),
            next(me, .text, "Train is late", own: "o7", build: { $0.delivery = .sending }),
            next(me, .text, "Did you get this?", own: "o8", build: { $0.delivery = .failed; $0.failReason = "Recipient unavailable" })
        ]
    }()

    /// Thirty chat rows: 1:1 and rooms, pinned, muted, with a draft, typing,
    /// mentions, an invitation, blocked, empty.
    public static let chats: [ChatSummary] = {
        let names = [
            "Alice Smith", "bob", "Hiking club", "Dmitry Ivanov", "Mum", "Work", "Eve", "Frank Miller",
            "Book club", "Grace", "Heidi Klum", "Ivan", "Judy", "Climbing", "Kate", "Leo", "Mallory",
            "Neighbours", "Olivia", "Peggy", "Quentin", "Rupert", "Sybil", "Trent", "Uma", "Victor",
            "Walter", "Xena", "Yuri", "Zoe"
        ]
        let rooms: Set = ["Hiking club", "Work", "Book club", "Climbing", "Neighbours"]
        return names.enumerated().map { index, name in
            let isRoom = rooms.contains(name)
            let jid = name.lowercased().replacingOccurrences(of: " ", with: ".") + (isRoom ? "@conference.example.org" : "@example.org")
            let date = ago(Double(index * index) * 37 + 3)
            var chat = ChatSummary(
                id: chat(jid), title: name, isRoom: isRoom,
                presence: isRoom ? nil : [Presence.online, .away, .busy, .offline][index % 4],
                last: MessagePreview(text: "Message \(index + 1) about the weekend plans and the train", author: index % 3 == 0 ? "You" : (isRoom ? "Alice" : nil)),
                date: date, unread: [0, 2, 0, 120, 0, 1][index % 6]
            )
            switch index {
            case 0: chat.pinned = 1; chat.typing = ["Alice"]
            case 2: chat.pinned = 2; chat.unreadMentions = 1; chat.unread = 5
            case 5: chat.mute = .forever; chat.unread = 34
            case 6: chat.draft = "half-written reply"
            case 7: chat.last = MessagePreview(transcript[3])
            case 8: chat.invited = true; chat.last = nil
            case 9: chat.mute = .until(now.addingTimeInterval(3600))
            case 12: chat.blocked = true; chat.unread = 0
            case 13: chat.roomState = .joining
            case 29: chat.last = nil; chat.date = nil
            default: break
            }
            chat.encrypted = !isRoom && index % 2 == 0
            return chat
        }
    }()

    /// Every outcome, both ways, audio and video.
    public static let calls: [CallItem] = {
        let outcomes: [CallLog.Outcome] = [.ended, .missed, .declined, .unanswered, .failed, .otherDevice]
        return outcomes.enumerated().flatMap { index, outcome in
            [false, true].map { outgoing in
                let minutes = Double(index * 2 + (outgoing ? 1 : 0)) * 300
                return CallItem(
                    id: "call-\(index)-\(outgoing)", peer: chat(index % 2 == 0 ? alice.jid : bob.jid),
                    name: index % 2 == 0 ? alice.name : bob.name, date: ago(minutes),
                    log: CallLog(outcome: outcome, outgoing: outgoing, video: index % 3 == 0, duration: outcome == .ended ? 754 : 0)
                )
            }
        }
    }()

    public static let contacts: [Contact] = [
        Contact(jid: alice.jid, name: alice.name, presence: .online, status: "Packing for Saturday"),
        Contact(jid: bob.jid, name: bob.name, presence: .away, lastSeen: ago(5)),
        Contact(jid: "dima@example.org", name: "Dmitry Ivanov", presence: .busy),
        Contact(jid: "eve@example.org", name: "Eve", subscription: .weShare, presence: .offline, lastSeen: ago(60 * 26)),
        Contact(jid: "frank@example.org", name: "Frank Miller", subscription: .none, requested: true),
        Contact(jid: "mallory@example.org", name: "Mallory", blocked: true)
    ]

    public static let occupants: [Occupant] = [
        Occupant(nick: "Alice", jid: alice.jid, rank: .owner),
        Occupant(nick: "Me", jid: account, rank: .admin, isMe: true),
        Occupant(nick: "Dima", rank: .moderator, presence: .busy),
        Occupant(nick: "bob", jid: bob.jid, rank: .member, presence: .away),
        Occupant(nick: "guest42", rank: .reader, presence: .offline)
    ]

    public static let accounts: [Account] = [
        Account(jid: account, name: "Me", connection: .online),
        Account(jid: "me@work.example.com", name: "Me at work", connection: .reconnecting(retryIn: 8))
    ]
}

extension LockClient {
    /// A store Face ID opens, or `Fixtures.pin` with it when `needsPin`.
    public static func fixture(biometry: Biometry? = .faceID, needsPin: Bool = false, canAskForThePerson: Bool = true) -> LockClient {
        LockClient(
            biometry: { biometry },
            canAskForThePerson: { canAskForThePerson },
            needsPin: { needsPin },
            setUp: { _ in nil },
            unlock: { pin, _ in pin == Fixtures.pin ? .opened : .refused("incorrect pin") },
            unlockWithSystem: { _ in nil },
            reset: { nil }
        )
    }
}

extension Fixtures {
    public static let pin = "135790"
}

extension SettingsClient {
    /// Settings kept in memory, so a preview's switches switch.
    @MainActor
    public static func fixture() -> SettingsClient {
        final class Store: @unchecked Sendable {
            var privacy = PrivacySettings(deliveryReceipts: true, typingStatus: true, messagesFromStrangers: false, callsFromStrangers: true)
            var appearance = Appearance.system
            var chatAutofocus = false
            var attachments = AttachmentSettings(automaticDownload: true, accessFromFiles: true, wifiLimitMegabytes: 32, cellularLimitMegabytes: 5)
            var autolock = 300
        }
        let store = Store()
        return SettingsClient(
            privacy: { store.privacy },
            setPrivacy: { store.privacy = $0 },
            appearance: { store.appearance },
            setAppearance: { store.appearance = $0 },
            chatAutofocus: { store.chatAutofocus },
            setChatAutofocus: { store.chatAutofocus = $0 },
            attachments: { store.attachments },
            setAttachments: { store.attachments = $0 },
            autolock: { store.autolock },
            setAutolock: { store.autolock = $0; return nil },
            lockNow: {},
            biometry: { .faceID },
            presenceKey: { .hardware },
            versions: { (app: "v 1.0.2 build 92 (feat/ui-redesign@0000000)", backend: "libtacky v1.1.6") },
            exportLogs: { nil },
            deleteLogs: {}
        )
    }
}

extension AccountsClient {
    /// `Fixtures.accounts` in memory: switches switch, removals remove.
    @MainActor
    public static func fixture() -> AccountsClient {
        final class Store: @unchecked Sendable {
            var accounts = Fixtures.accounts
            var disabled: Set<String> = []
            var status: [String: String] = [Fixtures.account: "At the beach until Monday"]
            var websocket: [String: String] = [:]
            var blocked = ["spam@example.net", "troll@example.org"]
            let ticks = FixtureBroadcast<Void>()

            func list() -> [Account] {
                accounts.map { account in
                    var account = account
                    if disabled.contains(account.jid) { account.connection = .disabled }
                    return account
                }
            }

            func changed() { ticks.yield() }
        }
        let store = Store()
        return AccountsClient(
            list: { store.list() },
            changes: { store.ticks.stream() },
            setEnabled: { jid, enabled in
                if enabled { store.disabled.remove(jid) } else { store.disabled.insert(jid) }
                store.changed()
            },
            details: { jid in
                store.list().first { $0.jid == jid }.map {
                    AccountDetails(account: $0, enabled: !store.disabled.contains(jid), status: store.status[jid] ?? "", websocketURL: store.websocket[jid] ?? "")
                }
            },
            setNickname: { jid, nickname in
                if let index = store.accounts.firstIndex(where: { $0.jid == jid }) { store.accounts[index].name = nickname }
                store.changed()
            },
            setStatus: { jid, status in store.status[jid] = status },
            setWebsocketURL: { jid, url in store.websocket[jid] = url },
            setPassword: { _, _, _ in },
            avatar: { _ in nil },
            publishAvatar: { _, _ in },
            clearAvatar: { _ in },
            clearHistory: { _ in },
            remove: { jid in
                store.accounts.removeAll { $0.jid == jid }
                store.changed()
            },
            deleteFromServer: { jid in
                store.accounts.removeAll { $0.jid == jid }
                store.changed()
            },
            blocked: { _ in store.blocked },
            unblock: { _, jids in store.blocked.removeAll { jids?.contains($0) ?? true } },
            server: { jid in
                ServerInfo(
                    domain: jid.split(separator: "@").last.map(String.init) ?? jid,
                    software: "ejabberd", version: "24.12", os: "Linux",
                    push: .supported,
                    identities: [.init(category: "server", type: "im", name: "ejabberd")],
                    features: ["urn:xmpp:mam:2", "urn:xmpp:blocking", "urn:xmpp:push:0", "urn:xmpp:http:upload:0", "urn:example:unknown"]
                )
            }
        )
    }
}

private struct FixtureRefusal: LocalizedError {
    let errorDescription: String?
}

extension OnboardingClient {
    /// `Fixtures.password` opens any address; another.im offers its own
    /// sign-in page, others do not; registration asks a name, a password
    /// and a picture, and offers a proof of work instead.
    @MainActor
    public static func fixture() -> OnboardingClient {
        let registration = AsyncStream.makeStream(of: RegistrationEvent.self)
        func steps(_ last: SignInProgress) -> AsyncStream<SignInProgress> {
            AsyncStream { continuation in
                Task {
                    for state in ["connecting", "authenticating", "binding"] {
                        continuation.yield(.state(state))
                        try? await Task.sleep(for: .milliseconds(300))
                    }
                    continuation.yield(last)
                    continuation.finish()
                }
            }
        }
        return OnboardingClient(
            accounts: { [] },
            enable: { _ in },
            signIn: { _, password, _ in steps(password == Fixtures.password ? .connected : .authFailed) },
            watch: { _ in steps(.connected) },
            remove: { _ in },
            finish: { _ in },
            oauthBegin: { jid, _ in
                guard jid.hasSuffix("@" + ServerChoice.default), let url = URL(string: "https://another.im/oauth/authorize") else {
                    throw FixtureRefusal(errorDescription: "the server registers no clients")
                }
                return url
            },
            oauthFinish: { jid, _ in jid },
            signInWithLink: { uri in
                guard uri.contains("?login") else { throw FixtureRefusal(errorDescription: "not a login link") }
                return Fixtures.account
            },
            registerStart: { _, _ in
                registration.continuation.yield(.form(challenges: ["captcha", "pow"], challenge: "captcha"))
                registration.continuation.yield(.media(variable: "ocr"))
            },
            registerEvents: { _ in registration.stream },
            registerForm: { _ in
                DataForm(instructions: "Choose a username and password to register with this server.", fields: [
                    FormField(variable: "FORM_TYPE", kind: .hidden, values: ["jabber:iq:register"]),
                    FormField(variable: "username", kind: .text, label: "Username", required: true),
                    FormField(variable: "password", kind: .textPrivate, label: "Password", required: true),
                    FormField(variable: "ocr", kind: .text, label: "Enter the text you see", required: true)
                ])
            },
            registerMedia: { _, _ in Data() },
            registerSubmit: { _, _ in registration.continuation.yield(.success) },
            registerChallenge: { _, _ in },
            registerCancel: { _ in },
            version: { "another.im 1.0.2" }
        )
    }
}

extension Fixtures {
    public static let password = "12345"
}

extension ChatListClient {
    /// `Fixtures.chats` and `Fixtures.requests` in memory; every action changes the row and says so.
    @MainActor
    public static func fixture() -> ChatListClient {
        final class Store: @unchecked Sendable {
            var rows = Fixtures.chats
            var requests = Fixtures.requests
            let ticks = FixtureBroadcast<ChatListChange>()
            let requestTicks = AsyncStream.makeStream(of: Void.self)

            func change(_ id: ChatID, _ edit: (inout ChatSummary) -> Void) {
                guard let index = rows.firstIndex(where: { $0.id == id }) else { return }
                edit(&rows[index])
                ticks.yield(.upsert(rows[index]))
            }

            func drop(_ id: ChatID) {
                rows.removeAll { $0.id == id }
                ticks.yield(.remove(id))
            }
        }
        let store = Store()
        return ChatListClient(
            load: { store.rows },
            changes: { store.ticks.stream() },
            markRead: { chat in store.change(chat.id) { $0.unread = 0; $0.unreadMentions = 0 } },
            setPinned: { chat, pinned in
                let next = (store.rows.map(\.pinned).max() ?? 0) + 1
                store.change(chat.id) { $0.pinned = pinned ? next : 0 }
            },
            mute: { chat, duration in
                store.change(chat.id) { $0.mute = duration.seconds.map { .until(Fixtures.now.addingTimeInterval(Double($0))) } ?? .forever }
            },
            setNotify: { chat, level in store.change(chat.id) { $0.mute = nil; if $0.isRoom { $0.notify = level } } },
            close: { chat in store.drop(chat.id) },
            leave: { chat in store.drop(chat.id) },
            acceptInvitation: { chat in store.change(chat.id) { $0.invited = false } },
            declineInvitation: { chat in store.drop(chat.id) },
            setBlocked: { chat, blocked in store.change(chat.id) { $0.blocked = blocked } },
            roster: {
                Fixtures.contacts.map { ContactHit(id: Fixtures.chat($0.jid), name: $0.name) }
                    + [ContactHit(id: Fixtures.chat("walker@example.org"), name: "Walker Texas")]
            },
            searchMessages: { account, query, after in
                // Two pages of the transcript's words, as if from Alice's chat.
                let found = Fixtures.transcript.filter { $0.body.localizedStandardContains(query) }
                let hits = found.map { MessageHit(chat: Fixtures.chat(Fixtures.alice.jid), key: $0.key, isRoom: false, preview: MessagePreview($0)) }
                guard account == Fixtures.account else { return MessageHitPage(hits: [], next: nil) }
                let start = after.flatMap { cursor in hits.firstIndex { $0.key == cursor.key }.map { $0 + 1 } } ?? 0
                let page = Array(hits.dropFirst(start).prefix(2))
                let more = start + page.count < hits.count
                return MessageHitPage(hits: page, next: more ? page.last.map { .init(key: $0.key, chat: $0.chat.jid) } : nil)
            },
            requests: { store.requests },
            requestChanges: { store.requestTicks.stream },
            movePinned: { chat, place in
                // The one at that place takes this one's: a swap, as a move by one is.
                if let other = store.rows.first(where: { $0.id.account == chat.id.account && $0.pinned == place }) {
                    store.change(other.id) { $0.pinned = chat.pinned }
                }
                store.change(chat.id) { $0.pinned = place }
            }
        )
    }
}
