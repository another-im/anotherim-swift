import Foundation
import SwiftUI
import UIKit

/// Messages picked out in the open chat (anotherim-js state/selection.ts,
/// itself `ChatPage.qml`'s `selectedRows`). The menu's Select picks the
/// first; while any is picked the chat is in selection mode: a tap on a row
/// picks or unpicks it, the header says how many, and the bar under the
/// list acts on them all. Unpicking the last leaves the mode, as on web.
///
/// Kept as the rows themselves, by their keys, because an action may come
/// after a row left the window; the window's own copy is preferred where it
/// has one (`messages(in:)`), being the newer. It goes when the chat does.
@MainActor
final class ChatSelectionModel: ObservableObject {
    @Published private(set) var picked: [TackyMessageKey: TackyMessage] = [:]

    var isActive: Bool { !picked.isEmpty }
    var count: Int { picked.count }

    func contains(_ message: TackyMessage) -> Bool {
        TackyMessageKey(message).map { picked[$0] != nil } ?? false
    }

    /// A row with no key cannot be named to the backend, and a notice or a run nobody can read is no one's
    /// message: none is picked. A call's line is, for Delete; Copy skips it.
    nonisolated static func isSelectable(_ message: TackyMessage) -> Bool {
        !message.isUnreadableRun && !message.isNotice && TackyMessageKey(message) != nil
    }

    /// Pick or unpick one message.
    func toggle(_ message: TackyMessage) {
        guard Self.isSelectable(message), let key = TackyMessageKey(message) else { return }
        if picked[key] != nil {
            picked[key] = nil
        } else {
            picked[key] = message
        }
    }

    func clear() {
        guard !picked.isEmpty else { return }
        picked = [:]
    }

    /// Rows gone from the chat (deleted here, removed) are picked no more:
    /// the count would name them, and an action would send what is gone.
    func drop(where gone: (TackyMessage) -> Bool) {
        let kept = picked.filter { !gone($0.value) }
        if kept.count != picked.count { picked = kept }
    }

    /// The picked messages oldest first, each as the window has it now when
    /// it still holds it.
    func messages(in window: [TackyMessage]) -> [TackyMessage] {
        var current = picked
        for message in window {
            guard let key = TackyMessageKey(message), current[key] != nil else { continue }
            current[key] = message
        }
        return current.values.sorted { $0.timestamp < $1.timestamp }
    }

    /// What Copy puts on the clipboard: the bodies, oldest first, one per line; a call's line has none.
    nonisolated static func copyText(_ messages: [TackyMessage]) -> String {
        messages.filter { $0.call == nil }.map(\.body).filter { !$0.isEmpty }.joined(separator: "\n")
    }

    /// Copy, which also ends the selection.
    func copy(_ messages: [TackyMessage]) {
        let text = Self.copyText(messages)
        if !text.isEmpty { UIPasteboard.general.string = text }
        clear()
    }
}

/// What the picked messages offer: each action only when every one of them
/// allows it, and Reply and Retry for exactly one -- there is no answering
/// two messages at once (anotherim-js chat-view.ts `#selectionActions`).
/// Delete offers the same two choices as a single message's, each where all
/// of them allow it.
struct ChatSelectionActions: Equatable {
    var reply = false
    var forward = false
    var copy = false
    var deleteForMe = false
    var deleteForEveryone = false
    var retry = false

    var delete: Bool { deleteForMe || deleteForEveryone }

    init(
        _ messages: [TackyMessage],
        canReply: (TackyMessage) -> Bool,
        canForward: (TackyMessage) -> Bool,
        canDeleteForMe: (TackyMessage) -> Bool,
        canRetract: (TackyMessage) -> Bool,
        canRetry: (TackyMessage) -> Bool
    ) {
        guard !messages.isEmpty else { return }
        let lone = messages.count == 1 ? messages.first : nil
        reply = lone.map(canReply) ?? false
        retry = lone.map(canRetry) ?? false
        forward = messages.allSatisfy(canForward)
        let words = messages.filter { $0.call == nil }
        copy = !words.isEmpty && words.allSatisfy { !$0.retracted && !$0.body.isEmpty }
        deleteForMe = messages.allSatisfy(canDeleteForMe)
        deleteForEveryone = messages.allSatisfy(canRetract)
    }
}

extension ChatSelectionActions {
    /// The delete dialog's words: how far a delete goes, for one message or several.
    static func deleteSubtitle(several: Bool, canRetract: Bool) -> String {
        switch (several, canRetract) {
        case (false, true):
            return String(localized: "Chat.message.delete.choice", defaultValue: "Delete for everyone retracts the message in this chat. Delete for me removes it from this device only")

        case (false, false):
            return String(localized: "Chat.message.delete.forMe.message", defaultValue: "The message will be removed from this device only. Others in the chat keep it")

        case (true, true):
            return String(localized: "Chat.selection.delete.choice", defaultValue: "Delete for everyone retracts these messages in this chat. Delete for me removes them from this device only")

        case (true, false):
            return String(localized: "Chat.selection.delete.forMe", defaultValue: "These messages will be removed from this device only. Others in the chat keep them")
        }
    }
}

// MARK: - Row marks

/// How a message row is drawn in selection mode.
enum ChatRowSelection: Equatable, Sendable {
    /// Not in selection mode.
    case off
    /// In selection mode; the row cannot be picked (a notice).
    case unavailable
    case unpicked
    case picked
}

/// The pin glyph, the check circle and the readers of each row of ours,
/// written into the rows' configs so a
/// change reconfigures and measures again exactly the rows it touches: a
/// row is configured once (ScrollEngine), and the circle narrows the room
/// the bubble has, which may wrap its words again.
///
/// Kept, not worked out in the page's body: a redraw that changed neither
/// the rows nor the marks (a keystroke, a presence tick) then hands the
/// engine the very array it drew (ScrollEngine `sameStorage`), where a
/// fresh one cost a row-by-row diff of the whole window. Marked again only
/// when the rows, the pinned keys, the picked keys or the chat's readers
/// change. No row wears an eye: a read row of ours, in a room or a 1:1
/// chat, carries who read it (room-views.ts; the user, 2026-11-18: "Let it
/// work like Telegram").
struct ChatRowMarks {
    /// The rows as the list draws them.
    private(set) var rows: [ChatScreenItem] = []
    /// The window's pinned rows by their keys, for the pinned bar's words.
    private(set) var pinnedRows: [TackyMessageKey: TackyMessage] = [:]
    private var items: [ChatScreenItem] = []
    private var pinned: Set<TackyMessageKey> = []
    /// The picked keys; `nil` outside selection mode.
    private var picked: Set<TackyMessageKey>?
    /// Read receipts on (Settings, Privacy; libtacky's `send_chat_markers`):
    /// off, no readers at all, as no marker of ours goes out (chat-view.ts
    /// `readKey`; the user, 2026-10-31: "a way to disable read indicator
    /// completely").
    private var counting = true
    /// The chat's readers (ChatReaders.swift); `nil` until read.
    private var readers: [ChatRoomReader]?
    /// The search hit shown and its matched words (ChatSearch.swift).
    private var searchMark: ChatSearchMark?
    /// A room's hidden people (ChatHiddenSenders.swift).
    private var hiding: ChatHidingMark?
    private var isBlocked = false
    /// false in a group that is open or anonymous, or has not said yet
    private var canEncrypt = true
    private var isHeldByLobby = false
    private var longRules = ChatLongRules()
    /// the rows a correction made unread again that this visit has shown, by row id (ChatViewModel `sawEdited`)
    private var seenEdited: Set<String> = []
    private var isRoom = false
    /// the window holds the chat's newest row
    private var atTail = true
    private var presses = ChatQuickPresses()

    mutating func set(isRoom: Bool, atTail: Bool) {
        guard isRoom != self.isRoom || atTail != self.atTail else { return }
        self.isRoom = isRoom
        self.atTail = atTail
        mark()
    }

    mutating func set(presses: ChatQuickPresses) {
        guard presses != self.presses else { return }
        self.presses = presses
        mark()
    }

    mutating func set(items: [ChatScreenItem]) {
        self.items = items
        mark()
    }

    mutating func set(pinned: Set<TackyMessageKey>) {
        guard pinned != self.pinned else { return }
        self.pinned = pinned
        mark()
    }

    mutating func set(picked: Set<TackyMessageKey>?) {
        guard picked != self.picked else { return }
        self.picked = picked
        mark()
    }

    mutating func set(counting: Bool) {
        guard counting != self.counting else { return }
        self.counting = counting
        mark()
    }

    mutating func set(readers: [ChatRoomReader]?) {
        guard readers != self.readers else { return }
        self.readers = readers
        // Only a row whose readers changed is configured again (`apply`).
        mark()
    }

    mutating func set(searchMark: ChatSearchMark?) {
        guard searchMark != self.searchMark else { return }
        self.searchMark = searchMark
        mark()
    }

    mutating func set(hiding: ChatHidingMark?) {
        guard hiding != self.hiding else { return }
        self.hiding = hiding
        mark()
    }

    mutating func set(isBlocked: Bool) {
        guard isBlocked != self.isBlocked else { return }
        self.isBlocked = isBlocked
        mark()
    }

    mutating func set(canEncrypt: Bool, isHeldByLobby: Bool) {
        guard canEncrypt != self.canEncrypt || isHeldByLobby != self.isHeldByLobby else { return }
        self.canEncrypt = canEncrypt
        self.isHeldByLobby = isHeldByLobby
        mark()
    }

    mutating func set(longRules: ChatLongRules) {
        guard longRules != self.longRules else { return }
        self.longRules = longRules
        mark()
    }

    mutating func set(seenEdited: Set<String>) {
        guard seenEdited != self.seenEdited else { return }
        self.seenEdited = seenEdited
        mark()
    }

    private mutating func mark() {
        rows = Self.apply(
            to: items, pinned: pinned, picked: picked, readers: counting ? readers : nil, searchMark: searchMark, hiding: hiding,
            seenEdited: seenEdited, isBlocked: isBlocked, canEncrypt: canEncrypt, isHeldByLobby: isHeldByLobby,
            longRules: longRules, quick: ChatQuickResponses.marks(items, isRoom: isRoom, atTail: atTail, presses: presses)
        )
        pinnedRows = Self.pinnedRows(in: items, pinned: pinned)
    }

    static func apply(
        to items: [ChatScreenItem],
        pinned: Set<TackyMessageKey>,
        picked: Set<TackyMessageKey>?,
        readers: [ChatRoomReader]? = nil,
        searchMark: ChatSearchMark? = nil,
        hiding: ChatHidingMark? = nil,
        seenEdited: Set<String> = [],
        isBlocked: Bool = false,
        canEncrypt: Bool = true,
        isHeldByLobby: Bool = false,
        longRules: ChatLongRules = ChatLongRules(),
        quick: [Int64: ChatQuickMark] = [:]
    ) -> [ChatScreenItem] {
        let hiding = hiding?.keys.isEmpty == false ? hiding : nil
        guard isBlocked || !canEncrypt || longRules != ChatLongRules() || !pinned.isEmpty || picked != nil || readers != nil || searchMark != nil
            || hiding != nil || !seenEdited.isEmpty || !quick.isEmpty
        else {
            return items
        }
        return items.map { item in
            guard case .message(let container) = item else { return item }
            let message = container.message
            let key = TackyMessageKey(message)
            var config = container.config
            config.isPinned = key.map(pinned.contains) ?? false
            config.readBy = readers.map { Self.readBy(message, readers: $0) } ?? .none
            config.searchMatches = searchMark?.timestamp == message.timestamp ? searchMark?.ranges ?? [] : []
            config.isHidden = hiding?.veils(message) ?? false
            config.staysEdited = !message.unreadAgain && seenEdited.contains(message.rowID)
            config.isRefusedByBlock = isBlocked && message.isRefusedByBlock
            config.isRefusedByOpenRoom = !canEncrypt && message.isRefusedByOpenRoom
            config.isHeldByLobby = isHeldByLobby && config.isRefusedByOpenRoom
            if message.isTooLongToSend { config.longRules = longRules }
            if let mark = quick[message.timestamp] { config.quick = mark }
            if let picked {
                if !ChatSelectionModel.isSelectable(message) {
                    config.selection = .unavailable
                } else {
                    config.selection = key.map(picked.contains) == true ? .picked : .unpicked
                }
            }
            guard config != container.config else { return item }
            return .message(ChatMessageContainerItem(message: message, config: config))
        }
    }

    /// Who read `message` (room-views.ts `roomReadersOf`): every reader
    /// whose read point is at or past it, for a message of ours the server
    /// took -- not one still going or failed, withdrawn, or a call's record.
    static func readBy(_ message: TackyMessage, readers: [ChatRoomReader]) -> ChatReadBy {
        guard let delivery = MessageDelivery.of(message), delivery != .sending, delivery != .failed else { return .none }
        return ChatReadersModel.readBy(readers, timestamp: message.timestamp)
    }

    static func pinnedRows(in items: [ChatScreenItem], pinned: Set<TackyMessageKey>) -> [TackyMessageKey: TackyMessage] {
        guard !pinned.isEmpty else { return [:] }
        var rows: [TackyMessageKey: TackyMessage] = [:]
        for case .message(let container) in items {
            guard let key = TackyMessageKey(container.message), pinned.contains(key) else { continue }
            rows[key] = container.message
        }
        return rows
    }
}

/// What the message menu offers about pins: for this account, and for both or everyone where we may
struct ChatPinMenu: Equatable {
    /// not a tombstone, not a logged call
    var canPin = false
    var mine = false
    var shared = false
    var canShare = false
    var forEveryone = false
}

/// a shared pin's words: for both in a 1:1 chat, for everyone in a room (anotherim-js pin-entries.ts)
enum ChatPinWords {
    /// The bar's title for the pin shown at `position` of `count`, 0 the newest.
    static func title(count: Int, position: Int) -> String {
        if position == 0 { return String(localized: "Chat.pins.title", defaultValue: "Pinned message") }
        if count == 2 { return String(localized: "Chat.pins.previous", defaultValue: "Previous pinned message") }
        let number = count - position
        return String(localized: "Chat.pins.number", defaultValue: "Pinned message #\(number)")
    }

    static func pinShared(forEveryone: Bool) -> String {
        forEveryone
            ? String(localized: "Chat.pins.pinForEveryone", defaultValue: "Pin for everyone")
            : String(localized: "Chat.pins.pinForBoth", defaultValue: "Pin for both")
    }

    static func unpinShared(forEveryone: Bool) -> String {
        forEveryone
            ? String(localized: "Chat.pins.unpinForEveryone", defaultValue: "Unpin for everyone")
            : String(localized: "Chat.pins.unpinForBoth", defaultValue: "Unpin for both")
    }

    static func unpinSharedQuestion(forEveryone: Bool) -> String {
        forEveryone
            ? String(localized: "Chat.pins.unpinForEveryoneQuestion", defaultValue: "Unpin for everyone?")
            : String(localized: "Chat.pins.unpinForBothQuestion", defaultValue: "Unpin for both?")
    }

    static func pinned(shared: Bool, forEveryone: Bool) -> String {
        guard shared else { return String(localized: "Chat.pins.pinnedForMe", defaultValue: "Pinned for me") }
        return forEveryone
            ? String(localized: "Chat.pins.pinnedForEveryone", defaultValue: "Pinned for everyone")
            : String(localized: "Chat.pins.pinnedForBoth", defaultValue: "Pinned for both")
    }
}
