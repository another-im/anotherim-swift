import UIKit

struct ConversationScrollEngineState: Equatable {
    let items: [ConversationRowViewState]
    let update: ScrollEngineUpdate<RowId>
    let updateToken: UInt64
    let isLoadingOlder: Bool
    let contentInsets: UIEdgeInsets
    let scrollCommand: ScrollEngineScrollCommand<RowId>
    let scrollCommandToken: UInt64
}

extension ConversationScreenModel {
    var scrollEngineState: ConversationScrollEngineState {
        ConversationScrollEngineState(
            items: rowViewStates,
            update: mapListUpdate(state.pendingListUpdate),
            updateToken: UInt64(state.pendingListUpdateToken),
            isLoadingOlder: state.history.isLoadingOlder,
            contentInsets: state.viewport.contentInsets.uiEdgeInsets,
            scrollCommand: mapScrollCommand(state.viewport.pendingScrollCommand),
            scrollCommandToken: UInt64(state.viewport.pendingScrollCommandToken)
        )
    }

    private func mapListUpdate(_ update: ConversationListUpdate?) -> ScrollEngineUpdate<RowId> {
        guard let update else { return .none }
        switch update {
        case .reloadAll:
            return .reloadAll

        case .prepend(let rowIds):
            return .prepend(ids: rowIds)

        case .append(let rowIds):
            return .append(ids: rowIds)

        case .reconfigure(let rowIds):
            return .reloadItems(ids: rowIds)
        }
    }

    private func mapScrollCommand(_ command: ConversationScrollCommand?) -> ScrollEngineScrollCommand<RowId> {
        guard let command else { return .none }
        switch command {
        case .scrollToBottom(let animated):
            return .scrollToBottom(animated: animated)

        case .scrollToRow(let rowId, let anchor, let animated):
            return .scrollToItem(
                id: rowId,
                position: mapScrollPosition(anchor),
                animated: animated
            )
        }
    }

    private func mapScrollPosition(_ anchor: ConversationScrollAnchor) -> ScrollEngineScrollPosition {
        switch anchor {
        case .top:
            return .top

        case .center:
            return .center

        case .bottom:
            return .bottom
        }
    }
}

private extension ConversationEdgeInsets {
    var uiEdgeInsets: UIEdgeInsets {
        UIEdgeInsets(
            top: top,
            left: left,
            bottom: bottom,
            right: right
        )
    }
}
