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

struct MessageReactionSnapshot: Equatable {
    let reaction: String
    let count: Int
    let reactedByMe: Bool
}

struct MessageSnapshot: Equatable, Identifiable {
    let localID: String
    let dialogJID: BareJID
    let source: MessageSource
    let direction: MessageDirection
    let kind: MessageKind
    let encryption: MessageEncryptionState
    let delivery: MessageDeliveryState
    let displayed: Bool
    let fromJID: String
    let toJID: String
    let body: String?
    let edited: Bool
    let editTimestamp: Int64
    let retracted: Bool
    let hasReply: Bool
    let replyLocalID: String?
    let replyFromJID: String?
    let replyBody: String?
    let replyRetracted: Bool
    let reactions: [MessageReactionSnapshot]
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
    let retracted: Bool
    let timestamp: Int64
    let archiveSequence: Int64
    let direction: MessageDirection
    let delivery: MessageDeliveryState
    let displayed: Bool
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
            retracted: false,
            timestamp: 0,
            archiveSequence: 0,
            direction: .inbound,
            delivery: .received,
            displayed: false,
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
    let hasMoreBefore: Bool
    let firstArchiveID: String?
    let lastArchiveID: String?
}

enum MessageChatState: Equatable {
    case active
    case composing
    case paused
    case inactive
    case gone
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
    init(_ value: axc_message_change_kind_t) {
        self = value == AXC_MESSAGE_CHANGE_UPDATED ? .updated : .inserted
    }
}

extension MessageChatState {
    init?(_ value: axc_message_public_chat_state_t) {
        switch value {
        case AXC_MESSAGE_CHAT_STATE_PUBLIC_ACTIVE: self = .active
        case AXC_MESSAGE_CHAT_STATE_PUBLIC_COMPOSING: self = .composing
        case AXC_MESSAGE_CHAT_STATE_PUBLIC_PAUSED: self = .paused
        case AXC_MESSAGE_CHAT_STATE_PUBLIC_INACTIVE: self = .inactive
        case AXC_MESSAGE_CHAT_STATE_PUBLIC_GONE: self = .gone
        default: return nil
        }
    }

    var cValue: axc_message_public_chat_state_t {
        switch self {
        case .active: return AXC_MESSAGE_CHAT_STATE_PUBLIC_ACTIVE
        case .composing: return AXC_MESSAGE_CHAT_STATE_PUBLIC_COMPOSING
        case .paused: return AXC_MESSAGE_CHAT_STATE_PUBLIC_PAUSED
        case .inactive: return AXC_MESSAGE_CHAT_STATE_PUBLIC_INACTIVE
        case .gone: return AXC_MESSAGE_CHAT_STATE_PUBLIC_GONE
        }
    }
}

func reactionSnapshots(_ item: axc_message_snapshot_t) -> [MessageReactionSnapshot]? {
    guard item.reaction_count > 0 else { return [] }
    guard let reactions = item.reactions else { return nil }

    var snapshots: [MessageReactionSnapshot] = []
    snapshots.reserveCapacity(item.reaction_count)
    for index in 0 ..< item.reaction_count {
        guard let reaction = string(reactions[index].reaction) else { return nil }
        snapshots.append(MessageReactionSnapshot(
            reaction: reaction,
            count: reactions[index].count,
            reactedByMe: reactions[index].reacted_by_me
        ))
    }
    return snapshots
}

func messageSnapshot(_ item: axc_message_snapshot_t) -> MessageSnapshot? {
    guard
        let localID = string(item.local_id),
        let dialogValue = string(item.dialog_jid),
        let dialogJID = try? BareJID(dialogValue),
        let reactions = reactionSnapshots(item),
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
        encryption: MessageEncryptionState(item.encryption),
        delivery: MessageDeliveryState(item.delivery),
        displayed: item.displayed,
        fromJID: string(item.from_jid) ?? "",
        toJID: string(item.to_jid) ?? "",
        body: string(item.body),
        edited: item.edited,
        editTimestamp: item.edit_timestamp,
        retracted: item.retracted,
        hasReply: item.has_reply,
        replyLocalID: string(item.reply_local_id),
        replyFromJID: string(item.reply_from_jid),
        replyBody: string(item.reply_body),
        replyRetracted: item.reply_retracted,
        reactions: reactions,
        attachments: attachments,
        clientTimestamp: item.client_timestamp,
        serverTimestamp: item.has_server_timestamp ? item.server_timestamp : 0,
        archiveSequence: item.archive_sequence
    )
}

