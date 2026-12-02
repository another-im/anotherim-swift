import Foundation

// MARK: - Chats and history

extension TackyAPI {
    func chatList(_ acc: String) async throws -> [ChatEntry] {
        try await chatListRead(acc).rows
    }

    /// `chatlist get`, shared by whoever asks for the same account while it
    /// is out (web's `api.ts` `chatList`): the list, a chat screen and the
    /// pin mirror each read it on a `chatlist Changed`, and a connect brings
    /// several of those. `read` names the answer: two equal ones are one.
    func chatListRead(_ acc: String) async throws -> (read: Int, rows: [ChatEntry]) {
        let frame = TackyWire.Chatlist.get(acc: acc)
        let answer = try await backend.exchange(frame.module, frame.method, frame.args, sharedAs: "chatlist get \(acc)")
        return (answer.token, answer.reply.arrayValue.map(ChatEntry.init))
    }

    /// Mark a chat unread, or take the mark away (libtacky 1.2.5): the row
    /// comes again with `marked_unread`. Reading the chat takes it away by itself.
    func chatlistMarkUnread(_ acc: String, jid: String, on: Bool) async throws {
        _ = try await backend.request(TackyWire.Chatlist.markUnread(acc: acc, jid: jid, on: on))
    }

    func chatPin(_ acc: String, jid: String) async {
        await backend.tell(TackyWire.Chatlist.pin(acc: acc, jid: jid))
    }

    func chatUnpin(_ acc: String, jid: String) async {
        await backend.tell(TackyWire.Chatlist.unpin(acc: acc, jid: jid))
    }

    /// One window of a chat's history, oldest first. `tag` names the request
    /// for `messageCancel`; the chat screen uses `<chat>/<dir>`.
    func messageHistory(
        _ acc: String,
        chat: String,
        limit: Int = 50,
        tag: String,
        before: Int64? = nil,
        after: Int64? = nil
    ) async throws -> [TackyMessage] {
        try await backend.request(TackyWire.Message.history(acc: acc, chat: chat, after: after, before: before, limit: limit, tag: tag)).arrayValue.map(TackyMessage.init)
    }

    func messagePullTail(_ acc: String, chat: String) async {
        await backend.tell(TackyWire.Message.pull(acc: acc, event: "Tail", jid: chat))
    }

    func messageGoto(_ acc: String, chat: String, date: Int64, limit: Int = 50, tag: String, source: String = "local") async throws -> GotoResult {
        GotoResult(try await backend.request(TackyWire.Message.goto(acc: acc, chat: chat, date: date, limit: limit, source: source, tag: tag)))
    }

    func messageGotoReply(_ acc: String, chat: String, replyID: String, replyTo: String, limit: Int = 50, tag: String) async throws -> GotoResult {
        GotoResult(try await backend.request(TackyWire.Message.gotoReply(acc: acc, chat: chat, replyId: replyID, limit: limit, replyTo: replyTo, tag: tag)))
    }

    func messageSearch(_ acc: String, chat: String?, query: String, limit: Int = 30, tag: String, source: String = "local", before: Int64? = nil, beforeChatJID: String? = nil) async throws -> SearchPage {
        SearchPage(try await backend.request(TackyWire.Message.search(acc: acc, query: query, before: before, beforeChatJid: beforeChatJID, chat: chat, limit: limit, source: source, tag: tag)))
    }

    /// Drop a pending history/goto/search callback by its tag.
    func messageCancel(_ acc: String, tag: String) async {
        await backend.notify(TackyWire.Message.cancel(acc: acc, tag: tag))
    }

    func messageRawXML(_ acc: String, chat: String, id: String) async throws -> String {
        try await backend.request(TackyWire.Message.rawXml(acc: acc, chat: chat, id: id)).stringValue
    }

    /// A request: it answers the stored row's timestamp, the key its
    /// `message New` carries, once the row is stored and the stanza written;
    /// delivery is reported later as `message Status`. A send refused before
    /// anything is stored (a mention out of the body) throws the backend's
    /// words. `replyTo` makes it a XEP-0461 reply, the body stays unquoted.
    /// `mentions`: XEP-0372 references into `body`, code-point offsets (`RoomMentions`); left out when empty.
    @discardableResult
    /// `silent`: the recipient's client announces it with no sound (https://ns.another.im/silent/0, libtacky 1.1.4).
    func messageSend(_ acc: String, chat: String, body: String, replyToID: String? = nil, mentions: [TackyTypes.Mention] = [], silent: Bool = false) async throws -> Int64 {
        try await backend.call(TackyWire.Message.send(acc: acc, body: body, chat: chat, mentions: mentions.isEmpty ? nil : mentions, replyToId: replyToID, silent: silent ? true : nil))
    }

    /// a request: since 1.2.9 a correction that cannot go is an error, thrown in the backend's words
    func messageEdit(_ acc: String, chat: String, id: String, body: String) async throws {
        _ = try await backend.call(TackyWire.Message.edit(acc: acc, body: body, chat: chat, id: id))
    }

    /// Set, change or remove (`""`) the caption of one of our media rows
    /// (libtacky 1.1.5); the row comes again as `message Edited`. A request,
    /// so a refusal is thrown in the backend's words.
    func messageSetCaption(_ acc: String, chat: String, id: String, caption: String) async throws {
        _ = try await backend.request(TackyWire.Message.setCaption(acc: acc, caption: caption, chat: chat, id: id))
    }

    /// The earlier forms of a message, oldest first (`Message.has_history`).
    func messageRevisions(_ acc: String, chat: String, id: String) async throws -> [TackyTypes.MessageRevision] {
        try await backend.call(TackyWire.Message.revisions(acc: acc, chat: chat, id: id))
    }

    func messageRetract(_ acc: String, chat: String, id: String) async {
        await backend.tell(TackyWire.Message.retract(acc: acc, chat: chat, id: id))
    }

    /// Toggle one emoji on a row; the outcome is `message Reactions`. A
    /// request, not a notify: the backend refuses anything that is not one
    /// emoji (XEP-0444: text, two emoji) and a secret chat's reaction, and
    /// the refusal is its reply, thrown here in its words.
    func messageReact(_ acc: String, chat: String, id: String, emoji: String) async throws {
        _ = try await backend.request(TackyWire.Message.react(acc: acc, chat: chat, emoji: emoji, id: id))
    }

    func messageReactClear(_ acc: String, chat: String, id: String) async {
        await backend.tell(TackyWire.Message.clearReactions(acc: acc, chat: chat, id: id))
    }

    /// Send a failed row again; `plaintext` drops OMEMO for this one send.
    func messageResend(_ acc: String, chat: String, id: String, plaintext: Bool = false) async {
        await backend.notify(TackyWire.Message.resend(acc: acc, chat: chat, id: id, plaintext: plaintext))
    }

    func messageRetryUpload(_ acc: String, chat: String, id: String) async {
        await backend.tell(TackyWire.Message.retryUpload(acc: acc, chat: chat, id: id))
    }

    /// Every row of ours whose file is still only on this device --
    /// `uploading`, or `failed` and waiting for `retry_upload` -- with the
    /// path it is sent from, oldest first.
    func messagePendingUploads(_ acc: String) async throws -> [TackyTypes.PendingUpload] {
        try await backend.call(TackyWire.Message.pendingUploads(acc: acc))
    }

    /// Several files as one message, an album: each a path the backend
    /// uploads or a url already uploaded, the caption with them. Into an
    /// encrypted chat the backend sends them one by one and the caption
    /// after; either way every row comes back as `message New`.
    func messageSendAlbum(_ acc: String, chat: String, files: [TackyTypes.AlbumFile], caption: String = "", replyToID: String? = nil) async {
        await backend.tell(TackyWire.Message.sendAlbum(acc: acc, chat: chat, files: files, caption: caption, replyToId: replyToID))
    }

    /// Delete rows from this device only, by their row ids (since 1.2.0):
    /// nothing is retracted, the others keep them; `message Deleted` follows.
    func messageDelete(_ acc: String, chat: String, ids: [String]) async throws {
        _ = try await backend.request(TackyWire.Message.delete(acc: acc, chat: chat, ids: ids))
    }

    /// Forward from the backend's own row; the copy arrives as a `New` in `to`.
    func messageForward(_ acc: String, chat: String, id: String, to: String) async {
        await backend.tell(TackyWire.Message.forward(acc: acc, chat: chat, to: to, id: id))
    }

    func messageMarkOwnRead(_ acc: String, chat: String, id: String) async {
        await backend.tell(TackyWire.Message.markOwnRead(acc: acc, chat: chat, id: id))
    }

    /// Our read watermark in a chat (`message own_read`); 0 when none is kept.
    func messageOwnRead(_ acc: String, chat: String) async throws -> Int64 {
        try await backend.call(TackyWire.Message.ownRead(acc: acc, chat: chat)).timestamp ?? 0
    }

    /// The same watermark with how many rows are unread past it.
    func messageReadPoint(_ acc: String, chat: String) async throws -> (timestamp: Int64, unread: Int) {
        let reply = try await backend.call(TackyWire.Message.ownRead(acc: acc, chat: chat))
        return (reply.timestamp ?? 0, reply.unread ?? 0)
    }

    /// Who read a chat, each reader's newest XEP-0333 displayed marker and
    /// when it came (`read_at`), newest read first: a room's occupants, a 1:1
    /// chat's peer (libtacky 1.2.22); empty for a room's private chat (ChatReaders.swift).
    func messageReaders(_ acc: String, chat: String) async throws -> [TackyTypes.MessageReader] {
        try await backend.call(TackyWire.Message.readers(acc: acc, chat: chat))
    }

    /// The XEP-0333 `displayed` marker to the peer in a 1:1 (and the XEP-0490
    /// read point for our other devices); in a room only the XEP-0490 read point.
    func messageMarkDisplayed(_ acc: String, chat: String, id: String) async {
        await backend.tell(TackyWire.Message.markDisplayed(acc: acc, chat: chat, id: id))
    }

    /// XEP-0085: `active`, `composing`, `paused`, `inactive`, `gone`.
    func messageChatState(_ acc: String, chat: String, state: String) async {
        await backend.tell(TackyWire.Message.chatState(acc: acc, chat: chat, state: state))
    }

    /// Rows removed; events `message Cleared` and `chatlist Changed`.
    func messageClearHistory(_ acc: String, chat: String? = nil) async throws {
        _ = try await backend.request(TackyWire.Message.clearHistory(acc: acc, chat: chat))
    }

    /// A XEP-0363 slot for a file this client uploads itself; `size` is the
    /// plaintext size, the backend adds the GCM tag when it says `encrypt`.
    func messageUploadSlot(_ acc: String, chat: String, name: String, size: Int64, mime: String) async throws -> UploadSlot {
        UploadSlot(try await backend.request(TackyWire.Message.uploadSlot(acc: acc, chat: chat, name: name, size: Int(size), mime: mime)))
    }

    /// Send a share whose bytes are already on a server; the row arrives as `message New`.
    func messageSendFile(
        _ acc: String,
        chat: String,
        url: String,
        name: String = "",
        size: Int64? = nil,
        mime: String = "",
        thumb: String = "",
        thumbWidth: Int = 0,
        thumbHeight: Int = 0,
        kind: String? = nil,
        durationMilliseconds: Int64 = 0,
        hash: String? = nil,
        caption: String = "",
        replyToID: String? = nil
    ) async {
        await backend.tell(TackyWire.Message.sendFile(
            acc: acc,
            chat: chat,
            caption: caption.isEmpty ? nil : caption,
            duration: kind == nil ? nil : Int(durationMilliseconds),
            hash: hash,
            kind: kind,
            mime: mime,
            name: name,
            replyToId: replyToID,
            size: size.map { JSONValue.number(Double($0)) } ?? JSONValue.string(""),
            thumb: thumb,
            thumbHeight: thumbHeight,
            thumbWidth: thumbWidth,
            url: url
        ))
    }

    /// MEDIA.md §5.1: the chat's media rows of one kind, newest first.
    func messageMedia(_ acc: String, chat: String, kind: String, limit: Int = 60, before: Int64? = nil) async throws -> [TackyMessage] {
        try await backend.request(TackyWire.Message.media(acc: acc, chat: chat, kind: kind, before: before, limit: limit)).arrayValue.map(TackyMessage.init)
    }

    func messageMediaCounts(_ acc: String, chat: String) async throws -> [String: Int] {
        try await backend.request(TackyWire.Message.mediaCounts(acc: acc, chat: chat)).objectValue.mapValues(\.intValue)
    }

    /// The chat's XEP-0201 threads, newest activity first, roots included where stored.
    func messageThreads(_ acc: String, chat: String) async throws -> [TackyTypes.ThreadRow] {
        try await backend.call(TackyWire.Message.threads(acc: acc, chat: chat))
    }

    /// The thread the message `id` opens (THREADS.md §2): its id and
    /// the thread the message is itself in; `thread` is "" for a message that
    /// has no id yet and so cannot anchor one.
    func messageThreadID(_ acc: String, chat: String, id: String) async throws -> TackyTypes.MessageThreadAnchor {
        try await backend.call(TackyWire.Message.threadId(acc: acc, chat: chat, id: id))
    }

    /// Whether a file for this chat would go straight to the contact's device
    /// (JINGLE-FT.md §3.2): the full JID it would go to, or "" for a room, a
    /// chat with oneself, a contact with no capable device online, or the
    /// setting off.
    func messageP2PTarget(_ acc: String, chat: String, size: Int64 = 0) async throws -> String {
        try await backend.request(TackyWire.Message.p2pTarget(acc: acc, chat: chat, size: size > 0 ? Int(size) : nil)).stringValue
    }

    /// The url of a file this client uploaded for a row the backend already
    /// has: the answer to `message UploadNeeded`.
    func messageUploaded(_ acc: String, chat: String, id: String, url: String) async {
        await backend.tell(TackyWire.Message.uploaded(acc: acc, chat: chat, url: url, id: id))
    }

    /// Whether a chat's archive can search text, so a "Server" leg is worth
    /// offering. A refused form request throws the server's words, and is
    /// asked again next time (it answered false before libtacky 1.0.0-beta4).
    /// A chat's disappearing-messages timer in seconds, 0 when off; "not implemented" from a libtacky without it.
    func ephemeralTimer(_ acc: String, jid: String) async throws -> Int {
        try await backend.request(TackyWire.Ephemeral.getTimer(acc: acc, jid: jid)).intValue
    }

    /// Set a chat's disappearing-messages timer for both sides; 0 turns it off.
    func ephemeralSetTimer(_ acc: String, jid: String, seconds: Int) async throws {
        _ = try await backend.request(TackyWire.Ephemeral.setTimer(acc: acc, jid: jid, seconds: seconds))
    }

    func mamFulltextSupported(_ acc: String, chat: String) async throws -> Bool {
        try await backend.request(TackyWire.Mam.fulltextSupported(acc: acc, chat: chat)).boolValue
    }

    /// `{from_jid: name}` for everyone who has written in a chat.
    func authorGet(_ acc: String, chat: String) async throws -> [String: String] {
        try await backend.request(TackyWire.Author.get(acc: acc, chat: chat)).objectValue.mapValues(\.stringValue)
    }
}
