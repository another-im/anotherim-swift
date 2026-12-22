import Foundation

/// A room's pin mirrored into its XEP-0402 bookmark as XEP-0469 Bookmark
/// Pinning, so other clients of the account follow it (anotherim-js
/// state/room-mirror.ts, its pin half). The chat list's own synced list
/// (`chatlist pin`, urn:tacky:chatpins:0) stays the source and keeps the
/// order; this only copies a room's plain pinned/unpinned out, and takes
/// another client's change back in.
///
/// Out, on the user's own pin or unpin of a room here (`pin(_:acc:chat:pinned:)`):
/// `bookmarks pin`, which fails harmlessly for a room with no bookmark.
///
/// In, from `bookmarks <Changed>`: a pin that differs from what this session
/// last saw in the bookmark is another client's change and is taken into
/// the list (`chatlist pin`/`unpin`) unless the row already agrees, after a
/// short wait, so the same change from another of our devices through our
/// own node lands first. The first read of an account's bookmarks in a
/// session only notes what they say, as does a bookmark new to the session.
@MainActor
final class RoomPinMirror {
    static let shared = RoomPinMirror()

    /// How long a change read back waits for our own node to bring the same change (web's SETTLE_MS).
    static let settle: Duration = .seconds(2)

    /// Per account, each bookmarked room's pin as last seen; an account
    /// missing has not been read in this session.
    private(set) var seen: [String: [String: Bool]] = [:]
    private var runtime: XMPPRuntime?
    private var eventsTask: Task<Void, Never>?
    /// a sign-in tells every bookmark by itself: one read of them for the burst, per account
    private var reads: [String: Task<Void, Never>] = [:]
    static let gather: Duration = .milliseconds(500)

    private init() {}

    /// Listen from now on; the store is open.
    func attach(_ runtime: XMPPRuntime) async {
        guard eventsTask == nil else { return }
        self.runtime = runtime
        let events = await runtime.events { RoomPinMirror.wants($0) }
        eventsTask = Task { [weak self] in
            for await event in events {
                guard !Task.isCancelled else { return }
                self?.handle(event)
            }
        }
    }

    nonisolated static func wants(_ event: XMPPEvent) -> Bool {
        switch event.kind {
        case .connectionState(.ready), .room(.bookmarkChanged):
            return true

        default:
            return false
        }
    }

    /// The user pinned or unpinned a room here: its bookmark follows.
    func pin(_ api: TackyAPI, acc: String, chat: String, pinned: Bool) async {
        let room = RoomAddress.room(chat)
        // Noted first, so the bookmark's own <Changed> is not read back as another client's.
        if seen[acc] != nil { seen[acc]?[room] = pinned }
        _ = try? await api.bookmarksPin(acc, jid: room, pinned: pinned)
    }

    private func handle(_ event: XMPPEvent) {
        guard let acc = event.account?.rawValue, reads[acc] == nil else { return }
        reads[acc] = Task { [weak self] in
            try? await Task.sleep(for: Self.gather)
            self?.reads[acc] = nil
            await self?.read(acc)
        }
    }

    private func read(_ acc: String) async {
        guard let rows = try? await runtime?.api.bookmarksGet(acc) else { return }
        let changed = scan(acc: acc, rows: rows)
        guard !changed.isEmpty else { return }
        try? await Task.sleep(for: Self.settle)
        await adopt(acc: acc, rooms: changed)
    }

    /// Note the bookmarks' pins; answer the rooms whose pin another client changed.
    func scan(acc: String, rows: [TackyTypes.Bookmark]) -> [String] {
        let first = seen[acc] == nil
        let was = seen[acc] ?? [:]
        var now: [String: Bool] = [:]
        var changed: [String] = []
        for row in rows {
            let room = RoomAddress.room(row.jid)
            let pinned = row.pinned ?? false
            now[room] = pinned
            if !first, let before = was[room], before != pinned { changed.append(room) }
        }
        seen[acc] = now
        return changed
    }

    private func adopt(acc: String, rooms: [String]) async {
        guard let api = runtime?.api, let bookmarks = try? await api.bookmarksGet(acc), let rows = try? await api.chatList(acc) else { return }
        for room in rooms {
            guard let bookmark = bookmarks.first(where: { RoomAddress.room($0.jid) == room }),
                  let row = rows.first(where: { RoomAddress.sameChat($0.jid, room) })
            else { continue }
            let pinned = bookmark.pinned ?? false
            guard (row.pinned > 0) != pinned else { continue }
            if pinned {
                await api.chatPin(acc, jid: row.jid)
            } else {
                await api.chatUnpin(acc, jid: row.jid)
            }
        }
    }
}
