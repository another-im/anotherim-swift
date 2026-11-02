import AnotherModels
import Foundation

private struct DetailsRefusal: LocalizedError {
    let errorDescription: String?
}

extension ChatDetailsClient {
    /// Every chat of `Fixtures.chats` in memory: a room has `Fixtures.occupants`
    /// and lets us invite and change its topic, a 1:1 has its contact from
    /// `Fixtures.contacts` (or none: a stranger); Frank asks to see our status. Inviting anyone on `.invalid`
    /// is refused; what is written comes back on `changes`.
    @MainActor
    public static func fixture() -> ChatDetailsClient {
        final class Store: @unchecked Sendable {
            var details: [ChatID: ChatDetails] = [:]
            var ticks: [AsyncStream<Void>.Continuation] = []

            func tick() { ticks.forEach { $0.yield() } }
        }
        let store = Store()

        func make(_ chat: ChatID) -> ChatDetails {
            let row = Fixtures.chats.first { $0.id == chat }
            let title = row?.title ?? chat.jid
            if row?.isRoom == true {
                let header = ChatHeader(title: title, isRoom: true, status: .members(Fixtures.occupants.count), encrypted: true, members: Fixtures.occupants)
                let room = RoomDetails(
                    description: "Weekend walks and the gear for them.", subject: "Saturday: the ridge, 9:00 at the station",
                    nick: "Me", canInvite: true, canChangeSubject: true
                )
                return ChatDetails(header: header, mute: row?.mute, notify: row?.notify ?? .all, room: room)
            }
            if chat.jid == chat.account {
                return ChatDetails(header: ChatHeader(title: "Saved messages", isSelf: true))
            }
            let person = Fixtures.contacts.first { $0.jid == chat.jid || $0.name == title }
            var header = ChatHeader(title: title, encrypted: row?.encrypted ?? true)
            header.status = person?.lastSeen.map { .lastSeen($0) } ?? .presence(person?.presence ?? .offline)
            header.lock = person?.blocked == true ? .blocked : nil
            header.stranger = person == nil
            let contact = ContactDetails(
                inRoster: person != nil, rosterName: person?.name ?? "", ownName: person == nil || !title.contains(" ") ? nil : String(title.split(separator: " ")[0]),
                subscription: person?.subscription ?? .none, requested: person?.requested ?? false, asksUs: person?.jid == "frank@example.org",
                blocked: person?.blocked ?? false, status: person?.status
            )
            return ChatDetails(header: header, mute: row?.mute, contact: contact)
        }
        func get(_ chat: ChatID) -> ChatDetails {
            if let kept = store.details[chat] { return kept }
            let made = make(chat)
            store.details[chat] = made
            return made
        }
        func change(_ chat: ChatID, _ body: (inout ChatDetails) -> Void) {
            var details = get(chat)
            body(&details)
            store.details[chat] = details
            store.tick()
        }

        return ChatDetailsClient(
            details: { get($0) },
            changes: { _ in
                let (stream, continuation) = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))
                store.ticks.append(continuation)
                return stream
            },
            rename: { chat, name in
                change(chat) { details in
                    details.contact?.rosterName = name
                    if !name.isEmpty { details.header.title = name }
                }
            },
            requestSubscription: { chat in
                change(chat) { details in
                    details.contact?.inRoster = true
                    details.contact?.requested = true
                    details.header.stranger = false
                }
            },
            setSharing: { chat, shared in
                change(chat) { details in
                    guard var contact = details.contact else { return }
                    contact.asksUs = false
                    switch (contact.subscription, shared) {
                    case (.none, true): contact.subscription = .weShare
                    case (.theyShare, true): contact.subscription = .mutual
                    case (.weShare, false): contact.subscription = .none
                    case (.mutual, false): contact.subscription = .theyShare
                    default: break
                    }
                    details.contact = contact
                }
            },
            removeContact: { chat in
                change(chat) { details in
                    details.contact = ContactDetails(inRoster: false, subscription: .none, blocked: details.contact?.blocked ?? false)
                    details.header.stranger = true
                }
            },
            setBlocked: { chat, blocked in
                change(chat) { details in
                    details.contact?.blocked = blocked
                    details.header.lock = blocked ? .blocked : nil
                }
            },
            mute: { chat, duration in
                change(chat) { $0.mute = duration.seconds.map { .until(Date().addingTimeInterval(Double($0))) } ?? .forever }
            },
            setNotify: { chat, level in
                change(chat) { details in
                    details.mute = level == .none ? .forever : nil
                    if details.notify != nil { details.notify = level }
                }
            },
            setEncrypted: { chat, on in change(chat) { $0.header.encrypted = on } },
            setSubject: { chat, subject in change(chat) { $0.room?.subject = subject } },
            setNick: { chat, nick in
                guard !nick.isEmpty else { throw DetailsRefusal(errorDescription: "A nickname cannot be empty") }
                change(chat) { $0.room?.nick = nick }
            },
            invite: { chat, jids in
                let refused = jids.filter { $0.hasSuffix(".invalid") }
                change(chat) { details in
                    for jid in jids where !refused.contains(jid) {
                        details.header.members.append(Occupant(nick: String(jid.split(separator: "@")[0]), jid: jid, presence: .offline))
                    }
                }
                return Dictionary(uniqueKeysWithValues: refused.map { ($0, "Remote server not found") })
            },
            leave: { chat in change(chat) { $0.header.lock = .notJoined } },
            removeRoom: { chat in store.details[chat] = nil }
        )
    }
}
