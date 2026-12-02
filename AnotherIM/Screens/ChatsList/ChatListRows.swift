import Foundation

/// Every row the backend gave, per account, unsorted and unfiltered (a row the list does not draw is kept
/// all the same), and the ordered path of a `chatlist get` over them: the answer replaces the account's
/// rows, and every change that landed while it was out is laid again on top (it may be newer than the
/// answer; one older is followed by the newer ones and ends the same). An answer older than one already
/// landed, or one already landed (a read shared with another caller), is dropped, and so is an empty answer
/// for an account that has rows (a store not open yet, or reopening).
@MainActor
struct ChatListRows {
    /// A `chatlist get` on its way.
    struct Read {
        let owner: BareJID
        let ticket: UInt64
        /// Where its account's log stood when it went out.
        let logStart: Int
    }

    private(set) var all: [BareJID: [String: ChatListItem]] = [:]
    /// The changes that landed while a read of the account was out, laid again over its answer.
    private var logs: [BareJID: [ChatsListViewModel.RowChange]] = [:]
    private var inFlight: [BareJID: Int] = [:]
    private var ticket: UInt64 = 0
    private var landedTicket: [BareJID: UInt64] = [:]
    /// The answer that landed last per account (`chatListRead`'s `read`), and when: a shared read lands
    /// once, and a session coming up right after a full read does not ask again. Forgotten when a read
    /// fails or comes back empty, so the next `connected` reseeds.
    private var landedRead: [BareJID: (read: Int, at: ContinuousClock.Instant)] = [:]

    func entry(_ owner: BareJID, _ jid: String) -> ChatEntry? {
        all[owner]?[jid]?.entry
    }

    /// One change to the account's rows, logged for a read that is out. A row is only ever dropped by a
    /// `chatlist Remove`, never because it is not listed for now.
    mutating func apply(_ change: ChatsListViewModel.RowChange, for owner: BareJID) {
        lay(change, for: owner)
        if inFlight[owner, default: 0] > 0 {
            logs[owner, default: []].append(change)
        }
    }

    private mutating func lay(_ change: ChatsListViewModel.RowChange, for owner: BareJID) {
        switch change {
        case .item(let entry):
            guard !entry.jid.isEmpty else { return }
            let old = all[owner]?[entry.jid]?.entry
            all[owner, default: [:]][entry.jid] = ChatListItem(owner: owner, entry: ChatsListViewModel.merged(entry, over: old))

        case .remove(let jid):
            all[owner]?.removeValue(forKey: jid)

        case .cleared(let jid):
            let bare = ChatEntry.stripJoin(jid)
            for (key, item) in all[owner] ?? [:] where bare.isEmpty || item.entry.bareJID == bare {
                all[owner]?[key] = ChatListItem(owner: owner, entry: ChatsListViewModel.withoutTail(item.entry))
            }
        }
    }

    mutating func beginRead(_ owner: BareJID) -> Read {
        ticket &+= 1
        let read = Read(owner: owner, ticket: ticket, logStart: logs[owner]?.count ?? 0)
        logs[owner] = logs[owner] ?? []
        inFlight[owner, default: 0] += 1
        return read
    }

    mutating func endRead(_ read: Read) {
        inFlight[read.owner, default: 1] -= 1
        if inFlight[read.owner] == 0 {
            inFlight[read.owner] = nil
            logs[read.owner] = nil
        }
    }

    mutating func readFailed(_ owner: BareJID) {
        landedRead[owner] = nil
    }

    /// The answer of a read, laid as the ordered path says; true when it landed.
    mutating func land(_ read: Read, answer: (read: Int, rows: [ChatEntry]), at now: ContinuousClock.Instant) -> Bool {
        let owner = read.owner
        guard read.ticket > landedTicket[owner, default: 0] else { return false }
        guard landedRead[owner]?.read != answer.read else { return false }
        if answer.rows.isEmpty, !(all[owner] ?? [:]).isEmpty {
            landedRead[owner] = nil
            return false
        }
        landedTicket[owner] = read.ticket
        landedRead[owner] = (answer.read, now)

        // a row read again unchanged stays the reading the screen holds
        let held = all[owner] ?? [:]
        var rows: [String: ChatListItem] = [:]
        for entry in answer.rows where !entry.jid.isEmpty {
            if let old = held[entry.jid], old.entry == entry {
                rows[entry.jid] = old
            } else {
                rows[entry.jid] = ChatListItem(owner: owner, entry: entry)
            }
        }
        all[owner] = rows
        for change in (logs[owner] ?? []).dropFirst(read.logStart) {
            lay(change, for: owner)
        }
        return true
    }

    /// When the account's list last landed from a full read.
    func landedAt(_ owner: BareJID) -> ContinuousClock.Instant? {
        landedRead[owner]?.at
    }

    mutating func prune(keeping owners: Set<BareJID>) {
        all = all.filter { owners.contains($0.key) }
        landedTicket = landedTicket.filter { owners.contains($0.key) }
        landedRead = landedRead.filter { owners.contains($0.key) }
    }
}
