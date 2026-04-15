import Foundation

struct ConversationDaySeparatorRowState: Identifiable, Equatable {
    let id: RowId
    let date: Date
    let title: String

    init(
        row: DaySeparatorRowPlan
    ) {
        id = row.id
        date = row.date
        title = row.title
    }
}

enum ConversationRowViewState: Identifiable, Equatable {
    case daySeparator(ConversationDaySeparatorRowState)
    case message(ConversationMessageRowState)

    var id: RowId {
        switch self {
        case .daySeparator(let state):
            return state.id

        case .message(let state):
            return state.id
        }
    }
}

extension ConversationScreenModel {
    func rowViewState(for row: ConversationRowPlan) -> ConversationRowViewState? {
        switch row {
        case .daySeparator(let dayRow):
            return .daySeparator(
                ConversationDaySeparatorRowState(row: dayRow)
            )

        case .message(let messageRow):
            guard let state = messageRowState(for: messageRow) else {
                return nil
            }
            return .message(state)
        }
    }

    var rowViewStates: [ConversationRowViewState] {
        state.rows.compactMap(rowViewState(for:))
    }
}
