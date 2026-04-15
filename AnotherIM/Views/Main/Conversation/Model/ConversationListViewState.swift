import Foundation

struct ConversationListViewState: Equatable {
    let rows: [ConversationRowViewState]
    let contentInsets: ConversationEdgeInsets
    let pendingUpdate: ConversationListUpdate?
    let pendingScrollCommand: ConversationScrollCommand?
    let canRequestOlder: Bool
    let isAtBottom: Bool
}

extension ConversationScreenModel {
    var listViewState: ConversationListViewState {
        ConversationListViewState(
            rows: rowViewStates,
            contentInsets: state.viewport.contentInsets,
            pendingUpdate: state.pendingListUpdate,
            pendingScrollCommand: state.viewport.pendingScrollCommand,
            canRequestOlder: !state.history.isLoadingOlder
                && !state.history.didReachOlderEnd
                && !state.viewport.isPerformingProgrammaticScroll,
            isAtBottom: state.viewport.isAtBottom
        )
    }
}
