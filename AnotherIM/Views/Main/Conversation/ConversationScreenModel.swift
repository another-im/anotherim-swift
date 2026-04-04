import another_xmpp_swift
import Collections
import SwiftUI

// MARK: - Scroll Phase
enum ConversationScrollPhase: Equatable {
    case awaitingInitialMetrics
    case initialScrollPending
    case ready
}

// MARK: - Screen Model
@MainActor
final class ConversationScreenModel: ObservableObject {
    // MARK: Layout State
    @Published var inputHeight: CGFloat = 0
    @Published var keyboardHeight: CGFloat = 0
    @Published var isAtBottom = true
    @Published var phase: ConversationScrollPhase = .awaitingInitialMetrics
    @Published var bottomSafeAreaInset: CGFloat = 0

    // MARK: List Cache
    @Published private(set) var listItems: [ConversationListItem] = []
    @Published private(set) var rowModelsById: [String: ConversationMessageRowModel] = [:]

    // MARK: UI State
    @Published var isAttachmentErrorAlertPresented = false

    // MARK: List Rebuilding
    func rebuildListItems(
        messages: OrderedSet<Message>,
        conversation: Conversation?,
        currentUserJid: String?
    ) {
        let (items, rowModels) = AnotherIM.rebuildListItems(
            messages: messages,
            conversation: conversation,
            currentUserJid: currentUserJid,
            existingRowModels: rowModelsById
        )
        listItems = items
        rowModelsById = rowModels
    }

    // MARK: Layout Updates
    func updateInputHeight(_ newValue: CGFloat) {
        guard abs(inputHeight - newValue) > 0.5 else { return }
        inputHeight = newValue
    }

    func updateKeyboardHeight(_ newValue: CGFloat) {
        guard abs(keyboardHeight - newValue) > 0.5 else { return }
        keyboardHeight = newValue
    }

    func updateBottomSafeAreaInset(_ newValue: CGFloat) {
        guard abs(bottomSafeAreaInset - newValue) > 0.5 else { return }
        bottomSafeAreaInset = newValue
    }

    func updateIsAtBottom(_ newValue: Bool) {
        guard isAtBottom != newValue else { return }
        isAtBottom = newValue
    }

    func handleInitialMetricsIfNeeded(hasMessages: Bool) {
        guard hasMessages else { return }
        guard inputHeight > 0 else { return }
        guard phase == .awaitingInitialMetrics else { return }

        phase = .initialScrollPending
    }

    // MARK: Attachment Error
    func resetAttachmentErrorAlert() {
        isAttachmentErrorAlertPresented = false
    }
}

// MARK: - Computed Properties
extension ConversationScreenModel {
    var bottomOverlaySpacing: CGFloat {
        UIConstants.smallPadding
    }

    var bottomOverlayHeight: CGFloat {
        inputHeight + keyboardHeight + bottomSafeAreaInset + bottomOverlaySpacing
    }

    var listEdgeInsets: EdgeInsets {
        EdgeInsets(
            top: 0,
            leading: 0,
            bottom: bottomOverlayHeight,
            trailing: 0
        )
    }

    func shouldPerformInitialScroll(hasMessages: Bool) -> Bool {
        guard hasMessages else { return false }
        guard inputHeight > 0 else { return false }

        return phase == .initialScrollPending
    }
}
