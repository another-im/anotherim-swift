import another_xmpp_swift
import Foundation

enum ConversationListUpdate: Equatable {
    case reloadAll
    case prepend(rowIds: [RowId])
    case append(rowIds: [RowId])
    case reconfigure(rowIds: [RowId])
}

extension ConversationScreenModel {
    func clearPendingListUpdate() {
        state.pendingListUpdate = nil
    }

    func setPendingListUpdate(_ update: ConversationListUpdate) {
        state.pendingListUpdate = update
        state.pendingListUpdateToken += 1
    }

    func reloadAllRows() {
        rebuildRows()
        state.pendingListUpdate = .reloadAll
    }

    func reconfigureRows(for anchors: [MessageAnchor]) {
        guard !anchors.isEmpty else {
            return
        }

        let rowIds = state.rows.compactMap { row -> RowId? in
            guard case .message(let messageRow) = row else {
                return nil
            }
            return anchors.contains(messageRow.messageAnchor) ? messageRow.id : nil
        }

        guard !rowIds.isEmpty else {
            return
        }

        state.pendingListUpdate = .reconfigure(rowIds: rowIds)
    }

    func applyInitialMessages(_ messages: [Message]) {
        replaceAllMessages(messages)
        state.pendingListUpdate = .reloadAll
    }

    func applyOlderMessages(_ messages: [Message], didReachOlderEnd: Bool) {
        state.history.isLoadingOlder = false
        state.history.didReachOlderEnd = didReachOlderEnd

        let oldRowIds = Set(state.rows.map(\.id))
        upsertMessages(messages)

        let newRowIds = state.rows.map(\.id).filter { !oldRowIds.contains($0) }

        if newRowIds.isEmpty {
            state.pendingListUpdate = .reconfigure(
                rowIds: rowIds(for: messages.map(\.anchor))
            )
            return
        }

        if arePrepended(newRowIds: newRowIds) {
            state.pendingListUpdate = .prepend(rowIds: newRowIds)
        } else {
            state.pendingListUpdate = .reloadAll
        }
    }

    func applyNewMessages(_ messages: [Message]) {
        let oldRowIds = Set(state.rows.map(\.id))
        upsertMessages(messages)

        let newRowIds = state.rows.map(\.id).filter { !oldRowIds.contains($0) }

        if newRowIds.isEmpty {
            state.pendingListUpdate = .reconfigure(
                rowIds: rowIds(for: messages.map(\.anchor))
            )
            return
        }

        if areAppended(newRowIds: newRowIds) {
            state.pendingListUpdate = .append(rowIds: newRowIds)
        } else {
            state.pendingListUpdate = .reloadAll
        }
    }

    private func rowIds(for anchors: [MessageAnchor]) -> [RowId] {
        state.rows.compactMap { row in
            guard case .message(let messageRow) = row else {
                return nil
            }
            return anchors.contains(messageRow.messageAnchor) ? messageRow.id : nil
        }
    }

    private func arePrepended(newRowIds: [RowId]) -> Bool {
        guard !newRowIds.isEmpty else {
            return false
        }

        let prefix = Array(state.rows.prefix(newRowIds.count).map(\.id))
        return prefix == newRowIds
    }

    private func areAppended(newRowIds: [RowId]) -> Bool {
        guard !newRowIds.isEmpty else {
            return false
        }

        let suffix = Array(state.rows.suffix(newRowIds.count).map(\.id))
        return suffix == newRowIds
    }
}
