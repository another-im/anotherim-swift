import another_xmpp_swift
import Foundation
import SwiftUI

// MARK: - Model
@MainActor
final class ConversationScreenModel: ObservableObject {
    @Published var scrollPosition = TiledScrollPosition(
        autoScrollsToBottomOnAppend: true, // Auto-scroll when new messages arrive
        scrollsToBottomOnReplace: true // Start at bottom on initial load
    )

    @Published private(set) var isInitialLoading = true
    @Published private(set) var isPrependLoading = false
    @Published private(set) var isAppendLoading = false

    private(set) var dataSource = ListDataSource<ConversationScreenRow>()
    private var activeDialogId: String?
    private var didPerformInitialBottomSync = false

    func requestOlder() {
        guard !isPrependLoading else { return }
        Task {
            await appStore.send(.conversation(.loadOlder))
        }
    }

    func apply(state: ConversationState) {
        if activeDialogId != state.dialogId {
            activeDialogId = state.dialogId
            didPerformInitialBottomSync = false
        }

        isPrependLoading = state.isLoadingOlder
        isInitialLoading = state.isInitialLoading

        let rows = buildRows(from: state.messages)
        dataSource.apply(rows)

        performInitialBottomSyncIfNeeded(rows: rows)
    }
}

private extension ConversationScreenModel {
    func buildRows(from messages: [Message], calendar: Calendar = .current) -> [ConversationScreenRow] {
        guard !messages.isEmpty else { return [] }

        var rows: [ConversationScreenRow] = []
        rows.reserveCapacity(messages.count + max(1, messages.count / 8))

        var previousDayStart: Date?
        for message in messages {
            let messageDayStart = calendar.startOfDay(for: message.date)
            if previousDayStart != messageDayStart {
                rows.append(
                    .daySeparator(
                        .init(dayStart: messageDayStart)
                    )
                )
                previousDayStart = messageDayStart
            }
            rows.append(.message(message))
        }

        return rows
    }

    func performInitialBottomSyncIfNeeded(rows: [ConversationScreenRow]) {
        guard !isInitialLoading else { return }
        guard !rows.isEmpty else { return }
        guard !didPerformInitialBottomSync else { return }

        didPerformInitialBottomSync = true
        scrollPosition.autoScrollsToBottomOnAppend = true

        Task { @MainActor in
            await Task.yield()
            scrollPosition.scrollTo(edge: .bottom, animated: false)
        }
    }
}
