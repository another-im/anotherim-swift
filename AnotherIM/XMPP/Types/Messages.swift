import AnotherXMPPC
import Foundation

enum MessageDirection: Equatable {
    case inbound
    case outbound
}

enum MessageKind: Equatable {
    case chat
    case normal
    case groupchat
    case headline
    case error
    case unknown
}

enum MessageEncryptionState: Equatable {
    case none
    case omemo1
    case omemo2
    case decrypted
    case notForThisDevice
    case failed
}

enum MessageSource: Equatable {
    case direct
    case mam
    case carbonReceived
    case carbonSent
}

enum MessageDeliveryState: Equatable {
    case received
    case pending
    case sent
    case delivered
    case archived
    case failed
}

struct MessageTimelineKey: Comparable, Equatable {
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

struct MessageSnapshot: Equatable, Identifiable {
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
    let attachments: [AttachmentSnapshot]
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

struct MessageCursor: Equatable {
    let timestamp: Int64
    let archiveSequence: Int64
    let localID: String
}

struct MessagePage: Equatable {
    let operationID: XMPPOperationID
    let dialogJID: BareJID
    let items: [MessageSnapshot]
    let hasMore: Bool
    let before: MessageCursor?
}

struct MessageDetail: Equatable {
    let operationID: XMPPOperationID
    let message: MessageSnapshot
}

struct ChatSummarySnapshot: Equatable, Identifiable {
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

    static func empty(peerJID: BareJID) -> ChatSummarySnapshot {
        ChatSummarySnapshot(
            peerJID: peerJID,
            lastLocalID: "",
            preview: nil,
            previewTruncated: false,
            timestamp: 0,
            archiveSequence: 0,
            direction: .inbound,
            delivery: .received,
            encryption: .none,
            unreadCount: 0
        )
    }
}

struct ChatSnapshot: Equatable {
    let revision: UInt64
    let items: [ChatSummarySnapshot]
}

enum MessageChangeType: Equatable {
    case inserted
    case updated
    case read
}

struct MessageChange: Equatable {
    let type: MessageChangeType
    let dialogJID: BareJID
    let localID: String
    let revision: UInt64
}

enum MessageSemanticKind: Equatable {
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

struct MessageSemantic: Equatable {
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

enum MessageSyncReason: Equatable {
    case initial
    case catchUp
    case pagination
}

struct MessageSync: Equatable {
    let syncID: UInt64
    let reason: MessageSyncReason
    let dialogJID: BareJID?
    let importedCount: Int
    let complete: Bool
    let firstArchiveID: String?
    let lastArchiveID: String?
}

enum MessageChatState: Equatable {
    case composing
    case paused
    case inactive
}

struct MessageSendHandle: Equatable, Sendable {
    let localID: String
}

func mergeMessageSnapshots(_ current: [MessageSnapshot], with incoming: [MessageSnapshot]) -> [MessageSnapshot] {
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
        switch value {
        case AXC_MESSAGE_KIND_CHAT: self = .chat
        case AXC_MESSAGE_KIND_NORMAL: self = .normal
        case AXC_MESSAGE_KIND_GROUPCHAT: self = .groupchat
        case AXC_MESSAGE_KIND_HEADLINE: self = .headline
        case AXC_MESSAGE_KIND_ERROR: self = .error
        default: self = .unknown
        }
    }
}

extension MessageEncryptionState {
    init(_ value: axc_message_encryption_state_t) {
        switch value {
        case AXC_MESSAGE_ENCRYPTION_OMEMO1: self = .omemo1
        case AXC_MESSAGE_ENCRYPTION_OMEMO2: self = .omemo2
        case AXC_MESSAGE_ENCRYPTION_DECRYPTED: self = .decrypted
        case AXC_MESSAGE_ENCRYPTION_NOT_FOR_THIS_DEVICE: self = .notForThisDevice
        case AXC_MESSAGE_ENCRYPTION_FAILED: self = .failed
        default: self = .none
        }
    }
}

extension MessageSource {
    init(_ value: axc_message_source_t) {
        switch value {
        case AXC_MESSAGE_SOURCE_MAM: self = .mam
        case AXC_MESSAGE_SOURCE_CARBON_RECEIVED: self = .carbonReceived
        case AXC_MESSAGE_SOURCE_CARBON_SENT: self = .carbonSent
        default: self = .direct
        }
    }
}

extension MessageDeliveryState {
    init(_ value: axc_message_delivery_state_t) {
        switch value {
        case AXC_MESSAGE_DELIVERY_PENDING: self = .pending
        case AXC_MESSAGE_DELIVERY_SENT: self = .sent
        case AXC_MESSAGE_DELIVERY_DELIVERED: self = .delivered
        case AXC_MESSAGE_DELIVERY_ARCHIVED: self = .archived
        case AXC_MESSAGE_DELIVERY_FAILED: self = .failed
        default: self = .received
        }
    }
}

extension MessageChangeType {
    init(_ value: axc_message_change_type_t) {
        switch value {
        case AXC_MESSAGE_CHANGE_UPDATED: self = .updated
        case AXC_MESSAGE_CHANGE_READ: self = .read
        default: self = .inserted
        }
    }
}

extension MessageSemanticKind {
    init(_ value: axc_message_semantic_kind_t) {
        switch value {
        case AXC_MESSAGE_SEMANTIC_CHAT_COMPOSING: self = .composing
        case AXC_MESSAGE_SEMANTIC_CHAT_PAUSED: self = .paused
        case AXC_MESSAGE_SEMANTIC_CHAT_INACTIVE: self = .inactive
        case AXC_MESSAGE_SEMANTIC_CHAT_GONE: self = .gone
        case AXC_MESSAGE_SEMANTIC_RECEIPT_REQUESTED: self = .receiptRequested
        case AXC_MESSAGE_SEMANTIC_RECEIPT_RECEIVED: self = .receiptReceived
        case AXC_MESSAGE_SEMANTIC_MARKABLE: self = .markable
        case AXC_MESSAGE_SEMANTIC_DISPLAYED: self = .displayed
        default: self = .active
        }
    }
}

extension MessageSyncReason {
    init(_ value: axc_message_sync_reason_t) {
        switch value {
        case AXC_MESSAGE_SYNC_CATCH_UP: self = .catchUp
        case AXC_MESSAGE_SYNC_PAGINATION: self = .pagination
        default: self = .initial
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
        let dialogJID = try? BareJID(dialogValue),
        let attachments = attachmentSnapshots(item)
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
        attachments: attachments,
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
