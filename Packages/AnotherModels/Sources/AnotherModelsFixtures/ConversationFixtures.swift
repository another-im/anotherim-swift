import AnotherFormat
import AnotherModels
import Foundation

public extension Fixtures {
    /// A long chat with Alice: `count` lines of small talk, one every few
    /// minutes over several days, encrypted, then the transcript of every
    /// kind. Just before it: three notices in a row, a picture without a
    /// caption and a line that went in the clear.
    static func history(count: Int = 240) -> [MessageItem] {
        let start = transcript.first?.date ?? now
        let lines = [
            "Morning!", "Did you see the forecast?", "Rain until Thursday, then sun.",
            "Perfect for Saturday then", "I'll bring the map", "Should we ask Bob too?",
            "He said maybe. He's got a cold.", "Poor thing", "Let's decide on Friday",
            "A longer one, to see how a message that runs over several lines wraps in its bubble and where the time goes."
        ]
        return (0 ..< count).map { index in
            let date = start.addingTimeInterval(-Double(count - index) * 60 * 23)
            let mine = index % 3 == 1
            var item = MessageItem(
                key: Int64(date.timeIntervalSince1970 * 1_000_000), ownID: mine ? "h\(index)" : "",
                sender: mine ? me : alice, body: "\(lines[index % lines.count]) (\(index + 1))"
            )
            if mine { item.delivery = .read }
            item.encryption = .omemo
            switch count - index {
            case 4 ... 6:
                item.kind = .notice
                item.body = "Alice's devices changed"
                item.delivery = nil

            case 2:
                item.kind = .media
                item.body = ""
                item.attachments = [Attachment(kind: .image, name: "summit.jpg", mime: "image/jpeg", size: 640_000, aspect: 3.0 / 4)]

            case 1:
                item.body = "Sent from the old phone"
                item.encryption = .none

            default:
                break
            }
            return item
        } + transcript.map { row in
            var row = row
            if row.encryption == .none { row.encryption = .omemo }
            return row
        }
    }

    static let aliceHeader = ChatHeader(
        title: alice.name, status: .presence(.online), encrypted: true,
        readUpTo: transcript[transcript.count - 4].key, ownReadUpTo: transcript[transcript.count - 9].key
    )
}

extension ConversationClient {
    /// `Fixtures.history()` in memory: pages of it, jumps into it, and what
    /// is sent coming back as `New`, then read by Alice a moment later.
    @MainActor
    public static func fixture(rows: [MessageItem] = Fixtures.history(), header: ChatHeader = Fixtures.aliceHeader) -> ConversationClient {
        final class Store: @unchecked Sendable {
            var rows: [MessageItem]
            var clock: Int64
            var pinned: [PinnedMessage] = []
            let events = AsyncStream.makeStream(of: ConversationEvent.self)
            init(rows: [MessageItem]) { (self.rows, clock) = (rows, rows.last?.key ?? 0) }

            func nextKey() -> Int64 {
                clock = max(clock + 1_000_000, Int64(Date().timeIntervalSince1970 * 1_000_000))
                return clock
            }

            func put(_ row: MessageItem) {
                var row = row
                if row.rowID.isEmpty { row.rowID = "row-\(row.key)" }
                rows.append(row)
                events.continuation.yield(.new(row))
                events.continuation.yield(.tail(row.key))
            }

            func change(_ key: Int64, _ edit: (inout MessageItem) -> Void) {
                guard let index = rows.firstIndex(where: { $0.key == key }) else { return }
                edit(&rows[index])
                events.continuation.yield(.edited(rows[index]))
            }

            func page(_ page: HistoryPage) -> [MessageItem] {
                switch page {
                case .latest: Array(rows.suffix(50))
                case .before(let key): Array(rows.filter { $0.key < key }.suffix(50))
                case .after(let key): Array(rows.filter { $0.key > key }.prefix(50))
                }
            }
        }
        // Every row stored, as the backend's are: an id to delete or pin it by.
        let store = Store(rows: rows.map { row in
            var row = row
            if row.rowID.isEmpty { row.rowID = "row-\(row.key)" }
            return row
        })
        store.pinned = header.pinned
        return ConversationClient(
            header: { _ in header },
            history: { _, page, _ in store.page(page) },
            jump: { _, target in
                let key: Int64? = switch target {
                case .key(let key): key
                case .reply(let row): row.reply?.key
                }
                guard let key, let index = store.rows.firstIndex(where: { $0.key == key }) else { return JumpResult(anchor: nil, messages: []) }
                let range = max(0, index - 25) ..< min(store.rows.count, index + 25)
                return JumpResult(anchor: key, messages: Array(store.rows[range]), reachesOldest: range.lowerBound == 0, reachesNewest: range.upperBound == store.rows.count)
            },
            cancel: { _, _ in },
            events: { _ in store.events.stream },
            send: { _, message in
                var row = MessageItem(key: store.nextKey(), ownID: UUID().uuidString, sender: Fixtures.me, body: message.text, delivery: .sent)
                if let reply = message.reply, let quoted = store.rows.first(where: { $0.key == reply }) {
                    row.reply = Reply(key: reply, author: quoted.sender.isMe ? "You" : quoted.sender.name, authorJID: quoted.sender.jid, preview: MessagePreview(quoted))
                }
                store.put(row)
            },
            edit: { _, message, text in store.change(message.key) { $0.body = text; $0.edited = true } },
            retract: { _, message in store.change(message.key) { $0.kind = .retracted; $0.body = "" } },
            react: { _, message, emoji in
                store.change(message.key) { row in
                    if let index = row.reactions.firstIndex(where: { $0.emoji == emoji && $0.mine }) {
                        row.reactions.remove(at: index)
                    } else {
                        row.reactions.append(Reaction(emoji: emoji, reactors: [Fixtures.account], mine: true))
                    }
                }
            },
            resend: { _, message in store.change(message.key) { $0.delivery = .sent; $0.failReason = nil } },
            forward: { _, _, _ in },
            sendFiles: { _, files, caption in
                let attachments = files.map { Attachment(kind: Attachment.Kind(kind: "", type: "", mime: $0.mime), name: $0.name, mime: $0.mime, size: $0.size) }
                store.put(MessageItem(key: store.nextKey(), ownID: UUID().uuidString, sender: Fixtures.me, kind: .media, body: caption, attachments: attachments, delivery: .sent))
            },
            sendVoice: { _, _, duration in
                store.put(MessageItem(
                    key: store.nextKey(), ownID: UUID().uuidString, sender: Fixtures.me, kind: .media,
                    attachments: [Attachment(kind: .voice, mime: "audio/ogg", duration: duration)], delivery: .sent
                ))
            },
            revisions: { _, message in [Revision(date: message.date.addingTimeInterval(-60), body: "Edited: see you at 8")] },
            readers: { _, _ in ["Alice", "bob"] },
            markRead: { _, _ in },
            chatState: { _, _ in },
            draft: { _ in ("", nil) },
            saveDraft: { _, _ in },
            setEncrypted: { _, _ in },
            media: { _, _, _ in .remote },
            mediaChanges: { _, _, _ in AsyncStream { $0.finish() } },
            fetchMedia: { _, _, _ in },
            acceptInvitation: { _, _ in },
            declineInvitation: { _, _ in },
            search: { chat, query in
                store.rows.filter { $0.body.localizedStandardContains(query) }.reversed()
                    .map { MessageHit(chat: chat, key: $0.key, isRoom: false, preview: MessagePreview($0)) }
            },
            setPinned: { _, key, pinned in
                let sharedID = store.pinned.first { $0.key == key }?.sharedID
                store.pinned.removeAll { $0.key == key }
                if pinned || sharedID != nil, let message = store.rows.first(where: { $0.key == key }) {
                    store.pinned.insert(PinnedMessage(key: key, preview: MessagePreview(message), sharedID: sharedID, own: pinned), at: 0)
                }
                var next = header
                next.pinned = store.pinned
                store.events.continuation.yield(.header(next))
            },
            addContact: { _ in store.events.continuation.yield(.header({ var next = header; next.stranger = false; return next }())) },
            block: { _ in store.events.continuation.yield(.header({ var next = header; next.lock = .blocked; return next }())) },
            unblock: { _ in store.events.continuation.yield(.header({ var next = header; next.lock = nil; return next }())) },
            rejoin: { _, _, _ in store.events.continuation.yield(.header({ var next = header; next.lock = nil; next.roomExit = nil; return next }())) },
            sendPlaintext: { _, message in store.change(message.key) { $0.delivery = .sent; $0.failReason = nil; $0.encryptFailed = false; $0.encryption = .none } },
            deleteForMe: { _, messages in
                let ids = messages.map(\.rowID)
                store.rows.removeAll { ids.contains($0.rowID) }
                store.events.continuation.yield(.deleted(ids))
            },
            setSharedPin: { _, rowID, pinned in
                guard let message = store.rows.first(where: { $0.rowID == rowID }) else { return }
                let own = store.pinned.first { $0.key == message.key }?.own ?? false
                store.pinned.removeAll { $0.key == message.key }
                if pinned || own {
                    store.pinned.insert(PinnedMessage(key: message.key, preview: MessagePreview(message), sharedID: pinned ? rowID : nil, own: own), at: 0)
                }
                var next = header
                next.pinned = store.pinned
                store.events.continuation.yield(.header(next))
            }
        )
    }
}
