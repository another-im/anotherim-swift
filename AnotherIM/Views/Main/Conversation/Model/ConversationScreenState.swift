import CoreGraphics
import Foundation

// MARK: - State
public struct ConversationScreenState: Equatable, Sendable {
    public var conversationId: String
    public var rows: [ConversationRowPlan]
    public var history: ConversationHistoryState
    public var viewport: ConversationViewportState
    public var composer: ConversationComposerState
    public var interaction: ConversationInteractionState

    public init(
        conversationId: String,
        rows: [ConversationRowPlan] = [],
        history: ConversationHistoryState = .init(),
        viewport: ConversationViewportState = .init(),
        composer: ConversationComposerState = .init(),
        interaction: ConversationInteractionState = .init()
    ) {
        self.conversationId = conversationId
        self.rows = rows
        self.history = history
        self.viewport = viewport
        self.composer = composer
        self.interaction = interaction
    }
}

// MARK: - State parts
public struct ConversationHistoryState: Equatable, Sendable {
    public var isLoadingOlder: Bool
    public var isLoadingNewer: Bool
    public var didReachOlderEnd: Bool
    public var didReachNewerEnd: Bool

    public init(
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

public struct ConversationViewportState: Equatable, Sendable {
    public var isAtBottom: Bool
    public var topVisibleRowId: RowId?
    public var bottomVisibleRowId: RowId?
    public var contentInsets: ConversationEdgeInsets
    public var keyboardHeight: CGFloat
    public var inputHeight: CGFloat
    public var pendingScrollCommand: ConversationScrollCommand?
    public var isPerformingProgrammaticScroll: Bool

    public init(
        isAtBottom: Bool = true,
        topVisibleRowId: RowId? = nil,
        bottomVisibleRowId: RowId? = nil,
        contentInsets: ConversationEdgeInsets = .zero,
        keyboardHeight: CGFloat = 0,
        inputHeight: CGFloat = 0,
        pendingScrollCommand: ConversationScrollCommand? = nil,
        isPerformingProgrammaticScroll: Bool = false
    ) {
        self.isAtBottom = isAtBottom
        self.topVisibleRowId = topVisibleRowId
        self.bottomVisibleRowId = bottomVisibleRowId
        self.contentInsets = contentInsets
        self.keyboardHeight = keyboardHeight
        self.inputHeight = inputHeight
        self.pendingScrollCommand = pendingScrollCommand
        self.isPerformingProgrammaticScroll = isPerformingProgrammaticScroll
    }
}

public struct ConversationComposerState: Equatable, Sendable {
    public var draftText: String
    public var replyToMessageId: String?
    public var editingMessageId: String?
    public var isFocused: Bool
    public var mode: ConversationComposerMode

    public init(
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

public enum ConversationComposerMode: Equatable, Sendable {
    case text
    case attachments
    case audio
}

public struct ConversationInteractionState: Equatable, Sendable {
    public var selectionMode: Bool
    public var selectedMessageIds: Set<String>
    public var swipedMessageId: String?
    public var highlightedMessageId: String?

    public init(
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

public struct ConversationEdgeInsets: Equatable, Sendable {
    public var top: CGFloat
    public var left: CGFloat
    public var bottom: CGFloat
    public var right: CGFloat

    public init(
        top: CGFloat,
        left: CGFloat,
        bottom: CGFloat,
        right: CGFloat
    ) {
        self.top = top
        self.left = left
        self.bottom = bottom
        self.right = right
    }

    public static let zero = ConversationEdgeInsets(
        top: 0,
        left: 0,
        bottom: 0,
        right: 0
    )
}

public enum ConversationScrollCommand: Equatable, Sendable {
    case scrollToBottom(animated: Bool)
    case scrollToRow(rowId: RowId, anchor: ConversationScrollAnchor, animated: Bool)
}

public enum ConversationScrollAnchor: Equatable, Sendable {
    case top
    case center
    case bottom
}
