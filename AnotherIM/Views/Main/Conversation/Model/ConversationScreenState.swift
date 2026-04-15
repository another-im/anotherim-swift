import CoreGraphics
import Foundation

// MARK: - State
struct ConversationScreenState: Equatable {
    var conversationId: String
    var rows: [ConversationRowPlan]
    var pendingListUpdate: ConversationListUpdate?
    var pendingListUpdateToken: Int
    var history: ConversationHistoryState
    var viewport: ConversationViewportState
    var composer: ConversationComposerState
    var interaction: ConversationInteractionState

    init(
        conversationId: String,
        rows: [ConversationRowPlan] = [],
        pendingListUpdate: ConversationListUpdate? = nil,
        pendingListUpdateToken: Int = 0,
        history: ConversationHistoryState = .init(),
        viewport: ConversationViewportState = .init(),
        composer: ConversationComposerState = .init(),
        interaction: ConversationInteractionState = .init()
    ) {
        self.conversationId = conversationId
        self.rows = rows
        self.pendingListUpdate = pendingListUpdate
        self.pendingListUpdateToken = pendingListUpdateToken
        self.history = history
        self.viewport = viewport
        self.composer = composer
        self.interaction = interaction
    }
}

// MARK: - State parts
struct ConversationHistoryState: Equatable {
    var isLoadingOlder: Bool
    var isLoadingNewer: Bool
    var didReachOlderEnd: Bool
    var didReachNewerEnd: Bool

    init(
        isLoadingOlder: Bool = false,
        isLoadingNewer: Bool = false,
        didReachOlderEnd: Bool = false,
        didReachNewerEnd: Bool = true
    ) {
        self.isLoadingOlder = isLoadingOlder
        self.isLoadingNewer = isLoadingNewer
        self.didReachOlderEnd = didReachOlderEnd
        self.didReachNewerEnd = didReachNewerEnd
    }
}

struct ConversationViewportState: Equatable {
    var isAtBottom: Bool
    var topVisibleRowId: RowId?
    var bottomVisibleRowId: RowId?
    var baseInsets: ConversationEdgeInsets
    var contentInsets: ConversationEdgeInsets
    var keyboardHeight: CGFloat
    var inputHeight: CGFloat
    var pendingScrollCommand: ConversationScrollCommand?
    var isPerformingProgrammaticScroll: Bool
    var pendingScrollCommandToken: Int

    init(
        isAtBottom: Bool = true,
        topVisibleRowId: RowId? = nil,
        bottomVisibleRowId: RowId? = nil,
        baseInsets: ConversationEdgeInsets = .zero,
        contentInsets: ConversationEdgeInsets = .zero,
        keyboardHeight: CGFloat = 0,
        inputHeight: CGFloat = 0,
        pendingScrollCommand: ConversationScrollCommand? = nil,
        isPerformingProgrammaticScroll: Bool = false,
        pendingScrollCommandToken: Int = 0
    ) {
        self.isAtBottom = isAtBottom
        self.topVisibleRowId = topVisibleRowId
        self.bottomVisibleRowId = bottomVisibleRowId
        self.baseInsets = baseInsets
        self.contentInsets = contentInsets
        self.keyboardHeight = keyboardHeight
        self.inputHeight = inputHeight
        self.pendingScrollCommand = pendingScrollCommand
        self.isPerformingProgrammaticScroll = isPerformingProgrammaticScroll
        self.pendingScrollCommandToken = pendingScrollCommandToken
    }
}

struct ConversationComposerState: Equatable {
    var draftText: String
    var replyToMessageId: String?
    var editingMessageId: String?
    var isFocused: Bool
    var mode: ConversationComposerMode

    init(
        draftText: String = "",
        replyToMessageId: String? = nil,
        editingMessageId: String? = nil,
        isFocused: Bool = false,
        mode: ConversationComposerMode = .text
    ) {
        self.draftText = draftText
        self.replyToMessageId = replyToMessageId
        self.editingMessageId = editingMessageId
        self.isFocused = isFocused
        self.mode = mode
    }
}

enum ConversationComposerMode: Equatable {
    case text
    case attachments
    case audio
}

struct ConversationInteractionState: Equatable {
    var selectionMode: Bool
    var selectedMessageIds: Set<String>
    var swipedMessageId: String?
    var highlightedMessageId: String?

    init(
        selectionMode: Bool = false,
        selectedMessageIds: Set<String> = [],
        swipedMessageId: String? = nil,
        highlightedMessageId: String? = nil
    ) {
        self.selectionMode = selectionMode
        self.selectedMessageIds = selectedMessageIds
        self.swipedMessageId = swipedMessageId
        self.highlightedMessageId = highlightedMessageId
    }
}

struct ConversationEdgeInsets: Equatable {
    var top: CGFloat
    var left: CGFloat
    var bottom: CGFloat
    var right: CGFloat

    static let zero = ConversationEdgeInsets(
        top: 0,
        left: 0,
        bottom: 0,
        right: 0
    )
}

enum ConversationScrollCommand: Equatable {
    case scrollToBottom(animated: Bool)
    case scrollToRow(rowId: RowId, anchor: ConversationScrollAnchor, animated: Bool)
}

enum ConversationScrollAnchor: Equatable {
    case top
    case center
    case bottom
}
