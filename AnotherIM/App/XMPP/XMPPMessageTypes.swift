import AnotherXMPPC
import Foundation

enum MessageDirection: Equatable, Sendable {
    case inbound
    case outbound
}

enum MessageKind: Equatable, Sendable {
    case chat
    case normal
    case groupchat
    case headline
    case error
    case unknown
}

enum MessageEncryptionState: Equatable, Sendable {
    case none
    case omemo1
    case omemo2
    case decrypted
    case notForThisDevice
    case failed
}

enum MessageSource: Equatable, Sendable {
    case direct
    case mam
    case carbonReceived
    case carbonSent
}

enum MessageDeliveryState: Equatable, Sendable {
    case received
    case pending
    case sent
    case delivered
    case archived
    case failed
}

struct MessageTimelineKey: Comparable, Equatable, Sendable {
    let timestamp: Int64
    let archiveSequence: Int64
    let localID: String

    static func < (lhs: MessageTimelineKey, rhs: MessageTimelineKey) -> Bool {
        if lhs.timestamp != rhs.timestamp {
            return lhs.timestamp < rhs.timestamp
        }
        if lhs.archiveSequence != rhs.archiveSequence {
            return lhs.archiveSequence < rhs.archiveSequence
        }
        return lhs.localID < rhs.localID
    }
}

struct MessageSnapshot: Equatable, Identifiable, Sendable {
    let localID: String
    let dialogJID: BareJID
    let source: MessageSource
    let direction: MessageDirection
    let kind: MessageKind
    let encryption: MessageEncryptionState
    let delivery: MessageDeliveryState
    let fromJID: String
    let toJID: String
    let body: String?
    let clientTimestamp: Int64
    let serverTimestamp: Int64
    let archiveSequence: Int64

    var id: String {
        localID
    }

    var timelineTimestamp: Int64 {
        serverTimestamp > 0 ? serverTimestamp : clientTimestamp
    }

    var timelineKey: MessageTimelineKey {
        MessageTimelineKey(
            timestamp: timelineTimestamp,
            archiveSequence: archiveSequence,
            localID: localID
        )
    }

    var timestamp: Date {
        Date(timeIntervalSince1970: TimeInterval(timelineTimestamp))
    }
}

struct MessageCursor: Equatable, Sendable {
    let timestamp: Int64
    let archiveSequence: Int64
    let localID: String
}

struct MessagePage: Equatable, Sendable {
    let operationID: XMPPOperationID
    let dialogJID: BareJID
    let items: [MessageSnapshot]
    let hasMore: Bool
    let before: MessageCursor?
}

struct ChatSummarySnapshot: Equatable, Identifiable, Sendable {
    let peerJID: BareJID
    let lastLocalID: String
    let preview: String?
    let previewTruncated: Bool
    let timestamp: Int64
    let archiveSequence: Int64
    let direction: MessageDirection
    let delivery: MessageDeliveryState
    let encryption: MessageEncryptionState
    let unreadCount: UInt64

    var id: BareJID {
        peerJID
    }

    var title: String {
        peerJID.localpart ?? peerJID.rawValue
    }

    var date: Date? {
        guard timestamp > 0 else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(timestamp))
    }
}

struct ChatSnapshot: Equatable, Sendable {
    let revision: UInt64
    let items: [ChatSummarySnapshot]
}

enum MessageChangeType: Equatable, Sendable {
    case inserted
    case updated
    case read
}

struct MessageChange: Equatable, Sendable {
    let type: MessageChangeType
    let dialogJID: BareJID
    let localID: String
    let revision: UInt64
}

enum MessageSemanticKind: Equatable, Sendable {
    case active
    case composing
    case paused
    case inactive
    case gone
    case receiptRequested
    case receiptReceived
    case markable
    case displayed
}

struct MessageSemantic: Equatable, Sendable {
    let kind: MessageSemanticKind
    let source: MessageSource
    let direction: MessageDirection
    let dialogJID: BareJID
    let fromJID: String
    let toJID: String
    let stanzaID: String?
    let targetID: String?
    let serverTimestamp: Int64
}

enum MessageSyncReason: Equatable, Sendable {
    case initial
    case catchUp
    case pagination
}

struct MessageSync: Equatable, Sendable {
    let syncID: UInt64
    let reason: MessageSyncReason
    let dialogJID: BareJID?
    let importedCount: Int
    let complete: Bool
    let firstArchiveID: String?
    let lastArchiveID: String?
}

enum MessageChatState: Equatable, Sendable {
    case composing
    case paused
    case inactive
}

struct MessageSendHandle: Equatable, Sendable {
    let localID: String
}

func mergeMessageSnapshots(
    _ current: [MessageSnapshot],
    with incoming: [MessageSnapshot]
) -> [MessageSnapshot] {
    var snapshotsByID = Dictionary(uniqueKeysWithValues: current.map { ($0.localID, $0) })
    for snapshot in incoming {
        snapshotsByID[snapshot.localID] = snapshot
    }
    return snapshotsByID.values.sorted { $0.timelineKey < $1.timelineKey }
}

extension MessageDirection {
    init(_ value: axc_message_direction_t) {
        self = value == AXC_MESSAGE_DIRECTION_OUTBOUND ? .outbound : .inbound
    }
}

extension MessageKind {
    init(_ value: axc_message_kind_t) {
        if value == AXC_MESSAGE_KIND_CHAT {
            self = .chat
        } else if value == AXC_MESSAGE_KIND_NORMAL {
            self = .normal
        } else if value == AXC_MESSAGE_KIND_GROUPCHAT {
            self = .groupchat
        } else if value == AXC_MESSAGE_KIND_HEADLINE {
            self = .headline
        } else if value == AXC_MESSAGE_KIND_ERROR {
            self = .error
        } else {
            self = .unknown
        }
    }
}

extension MessageEncryptionState {
    init(_ value: axc_message_encryption_state_t) {
        if value == AXC_MESSAGE_ENCRYPTION_OMEMO1 {
            self = .omemo1
        } else if value == AXC_MESSAGE_ENCRYPTION_OMEMO2 {
            self = .omemo2
        } else if value == AXC_MESSAGE_ENCRYPTION_DECRYPTED {
            self = .decrypted
        } else if value == AXC_MESSAGE_ENCRYPTION_NOT_FOR_THIS_DEVICE {
            self = .notForThisDevice
        } else if value == AXC_MESSAGE_ENCRYPTION_FAILED {
            self = .failed
        } else {
            self = .none
        }
    }
}

extension MessageSource {
    init(_ value: axc_message_source_t) {
        if value == AXC_MESSAGE_SOURCE_MAM {
            self = .mam
        } else if value == AXC_MESSAGE_SOURCE_CARBON_RECEIVED {
            self = .carbonReceived
        } else if value == AXC_MESSAGE_SOURCE_CARBON_SENT {
            self = .carbonSent
        } else {
            self = .direct
        }
    }
}

extension MessageDeliveryState {
    init(_ value: axc_message_delivery_state_t) {
        if value == AXC_MESSAGE_DELIVERY_PENDING {
            self = .pending
        } else if value == AXC_MESSAGE_DELIVERY_SENT {
            self = .sent
        } else if value == AXC_MESSAGE_DELIVERY_DELIVERED {
            self = .delivered
        } else if value == AXC_MESSAGE_DELIVERY_ARCHIVED {
            self = .archived
        } else if value == AXC_MESSAGE_DELIVERY_FAILED {
            self = .failed
        } else {
            self = .received
        }
    }
}

extension MessageChangeType {
    init(_ value: axc_message_change_type_t) {
        if value == AXC_MESSAGE_CHANGE_UPDATED {
            self = .updated
        } else if value == AXC_MESSAGE_CHANGE_READ {
            self = .read
        } else {
            self = .inserted
        }
    }
}

extension MessageSemanticKind {
    init(_ value: axc_message_semantic_kind_t) {
        if value == AXC_MESSAGE_SEMANTIC_CHAT_COMPOSING {
            self = .composing
        } else if value == AXC_MESSAGE_SEMANTIC_CHAT_PAUSED {
            self = .paused
        } else if value == AXC_MESSAGE_SEMANTIC_CHAT_INACTIVE {
            self = .inactive
        } else if value == AXC_MESSAGE_SEMANTIC_CHAT_GONE {
            self = .gone
        } else if value == AXC_MESSAGE_SEMANTIC_RECEIPT_REQUESTED {
            self = .receiptRequested
        } else if value == AXC_MESSAGE_SEMANTIC_RECEIPT_RECEIVED {
            self = .receiptReceived
        } else if value == AXC_MESSAGE_SEMANTIC_MARKABLE {
            self = .markable
        } else if value == AXC_MESSAGE_SEMANTIC_DISPLAYED {
            self = .displayed
        } else {
            self = .active
        }
    }
}

extension MessageSyncReason {
    init(_ value: axc_message_sync_reason_t) {
        if value == AXC_MESSAGE_SYNC_CATCH_UP {
            self = .catchUp
        } else if value == AXC_MESSAGE_SYNC_PAGINATION {
            self = .pagination
        } else {
            self = .initial
        }
    }
}

extension MessageChatState {
    var cValue: axc_message_chat_state_t {
        switch self {
        case .composing:
            return AXC_MESSAGE_CHAT_STATE_COMPOSING
        case .paused:
            return AXC_MESSAGE_CHAT_STATE_PAUSED
        case .inactive:
            return AXC_MESSAGE_CHAT_STATE_INACTIVE
        }
    }
}

func messageSnapshot(_ item: axc_message_item_t) -> MessageSnapshot? {
    guard
        let localID = string(item.local_id),
        let dialogValue = string(item.dialog_jid),
        let dialogJID = try? BareJID(dialogValue)
    else {
        return nil
    }

    return MessageSnapshot(
        localID: localID,
        dialogJID: dialogJID,
        source: MessageSource(item.source),
        direction: MessageDirection(item.direction),
        kind: MessageKind(item.kind),
        encryption: MessageEncryptionState(item.encryption_state),
        delivery: MessageDeliveryState(item.delivery_state),
        fromJID: string(item.from_jid) ?? "",
        toJID: string(item.to_jid) ?? "",
        body: item.has_body ? string(item.body) : nil,
        clientTimestamp: item.client_timestamp,
        serverTimestamp: item.server_timestamp,
        archiveSequence: item.archive_sequence
    )
}

extension MessageDirection {
    var cValue: axc_message_direction_t {
        switch self {
        case .inbound:
            return AXC_MESSAGE_DIRECTION_INBOUND
        case .outbound:
            return AXC_MESSAGE_DIRECTION_OUTBOUND
        }
    }
}

extension MessageSource {
    var cValue: axc_message_source_t {
        switch self {
        case .direct:
            return AXC_MESSAGE_SOURCE_DIRECT
        case .mam:
            return AXC_MESSAGE_SOURCE_MAM
        case .carbonReceived:
            return AXC_MESSAGE_SOURCE_CARBON_RECEIVED
        case .carbonSent:
            return AXC_MESSAGE_SOURCE_CARBON_SENT
        }
    }
}

extension MessageSemanticKind {
    var cValue: axc_message_semantic_kind_t {
        switch self {
        case .active:
            return AXC_MESSAGE_SEMANTIC_CHAT_ACTIVE
        case .composing:
            return AXC_MESSAGE_SEMANTIC_CHAT_COMPOSING
        case .paused:
            return AXC_MESSAGE_SEMANTIC_CHAT_PAUSED
        case .inactive:
            return AXC_MESSAGE_SEMANTIC_CHAT_INACTIVE
        case .gone:
            return AXC_MESSAGE_SEMANTIC_CHAT_GONE
        case .receiptRequested:
            return AXC_MESSAGE_SEMANTIC_RECEIPT_REQUESTED
        case .receiptReceived:
            return AXC_MESSAGE_SEMANTIC_RECEIPT_RECEIVED
        case .markable:
            return AXC_MESSAGE_SEMANTIC_MARKABLE
        case .displayed:
            return AXC_MESSAGE_SEMANTIC_DISPLAYED
        }
    }
}
