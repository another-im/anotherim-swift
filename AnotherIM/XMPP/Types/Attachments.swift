import AnotherXMPPC
import Foundation

struct MessageAttachmentDraft: Equatable, Identifiable, Sendable {
    let id: UUID
    let sourceURL: URL
    let name: String
    let mediaType: String?
    let byteCount: Int64

    var isImage: Bool {
        mediaType?.hasPrefix("image/") == true
    }

    var isVideo: Bool {
        mediaType?.hasPrefix("video/") == true
    }
}

struct AttachmentSnapshot: Equatable, Identifiable {
    let attachmentID: String
    let name: String?
    let mediaType: String?
    let plainByteCount: Int64
    let cipherByteCount: Int64
    let durationMilliseconds: Int64
    let width: UInt32
    let height: UInt32
    let cipher: AttachmentCipher
    let preparation: AttachmentPreparationState
    let transfer: AttachmentTransferState
    let storage: AttachmentStorageState
    let metadataTrust: AttachmentMetadataTrust
    let failureStage: AttachmentFailureStage
    let thumbnailAvailable: Bool
    let localAvailable: Bool
    let remoteAvailable: Bool

    var id: String {
        attachmentID
    }
}

enum AttachmentCipher: Equatable {
    case unset
    case aes256GCM
    case unsupported
    case unknown
}

enum AttachmentPreparationState: Equatable {
    case none
    case pending
    case done
    case failed
    case unknown
}

enum AttachmentTransferState: Equatable {
    case none
    case uploadPending
    case uploaded
    case failed
    case downloadPending
    case downloaded
    case unknown
}

enum AttachmentStorageState: Equatable {
    case missing
    case preparing
    case available
    case corrupt
    case unknown
}

enum AttachmentMetadataTrust: Equatable {
    case declared
    case verified
    case mismatch
    case unknown
}

enum AttachmentFailureStage: Equatable {
    case none
    case preparation
    case upload
    case download
    case verification
    case storage
    case unknown
}

enum AttachmentTransferKind: Equatable {
    case upload
    case download
}

struct AttachmentTransferToken: Equatable, Hashable {
    let transferID: UInt64
    let generation: UInt64
    let attachmentID: String
}

struct AttachmentTransferHeader: Equatable {
    let name: String
    let value: String
}

struct AttachmentTransferRequest: Equatable {
    let token: AttachmentTransferToken
    let kind: AttachmentTransferKind
    let sourceURI: String
    let destinationURI: String
    let remoteURI: String?
    let contentType: String?
    let headers: [AttachmentTransferHeader]
    let byteCount: UInt64
}

enum AttachmentTransferResponse: Equatable {
    case progress(UInt64)
    case completed(UInt64)
    case failed(AttachmentTransferFailure)
    case cancelled
}

enum AttachmentTransferFailure: Equatable {
    case transport
    case timeout
    case interrupted
    case internalFailure
}

func attachmentSnapshots(_ item: axc_message_item_t) -> [AttachmentSnapshot]? {
    guard item.attachment_count > 0 else { return [] }
    guard let attachments = item.attachments else { return nil }

    var snapshots: [AttachmentSnapshot] = []
    snapshots.reserveCapacity(item.attachment_count)
    for index in 0 ..< item.attachment_count {
        let attachment = attachments[index]
        guard let attachmentID = string(attachment.attachment_id) else { return nil }
        snapshots.append(AttachmentSnapshot(
            attachmentID: attachmentID,
            name: string(attachment.name),
            mediaType: string(attachment.media_type),
            plainByteCount: attachment.plain_size,
            cipherByteCount: attachment.cipher_size,
            durationMilliseconds: attachment.duration_ms,
            width: attachment.width,
            height: attachment.height,
            cipher: AttachmentCipher(attachment.cipher),
            preparation: AttachmentPreparationState(attachment.preparation_state),
            transfer: AttachmentTransferState(attachment.transfer_state),
            storage: AttachmentStorageState(attachment.storage_state),
            metadataTrust: AttachmentMetadataTrust(attachment.metadata_trust),
            failureStage: AttachmentFailureStage(attachment.failure_stage),
            thumbnailAvailable: attachment.thumbnail_available,
            localAvailable: attachment.local_available,
            remoteAvailable: attachment.remote_available
        ))
    }
    return snapshots
}

func attachmentTransferRequest(_ value: axc_attachment_transfer_request_t) -> AttachmentTransferRequest? {
    guard
        let attachmentID = string(value.attachment_id),
        let sourceURI = string(value.source_uri),
        let destinationURI = string(value.destination_uri),
        let kind = AttachmentTransferKind(value.kind),
        let headers = attachmentTransferHeaders(value)
    else {
        return nil
    }

    return AttachmentTransferRequest(
        token: AttachmentTransferToken(
            transferID: value.transfer_id,
            generation: value.generation,
            attachmentID: attachmentID
        ),
        kind: kind,
        sourceURI: sourceURI,
        destinationURI: destinationURI,
        remoteURI: string(value.remote_uri),
        contentType: string(value.content_type),
        headers: headers,
        byteCount: value.bytes
    )
}

func attachmentTransferToken(_ value: axc_attachment_transfer_cancel_t) -> AttachmentTransferToken? {
    guard let attachmentID = string(value.attachment_id) else { return nil }
    return AttachmentTransferToken(
        transferID: value.transfer_id,
        generation: value.generation,
        attachmentID: attachmentID
    )
}

private func attachmentTransferHeaders(_ value: axc_attachment_transfer_request_t) -> [AttachmentTransferHeader]? {
    guard value.header_count > 0 else { return [] }
    guard let headers = value.headers else { return nil }

    var copiedHeaders: [AttachmentTransferHeader] = []
    copiedHeaders.reserveCapacity(value.header_count)
    for index in 0 ..< value.header_count {
        guard
            let name = string(headers[index].name),
            let headerValue = string(headers[index].value)
        else {
            return nil
        }
        copiedHeaders.append(AttachmentTransferHeader(
            name: name,
            value: headerValue
        ))
    }
    return copiedHeaders
}

private extension AttachmentCipher {
    init(_ value: axc_attachment_cipher_t) {
        self = switch value {
        case AXC_ATTACHMENT_CIPHER_UNSET: .unset
        case AXC_ATTACHMENT_CIPHER_AES_256_GCM: .aes256GCM
        case AXC_ATTACHMENT_CIPHER_UNSUPPORTED: .unsupported
        default: .unknown
        }
    }
}

private extension AttachmentPreparationState {
    init(_ value: axc_attachment_preparation_state_t) {
        self = switch value {
        case AXC_ATTACHMENT_PREPARATION_NONE: .none
        case AXC_ATTACHMENT_PREPARATION_PENDING: .pending
        case AXC_ATTACHMENT_PREPARATION_DONE: .done
        case AXC_ATTACHMENT_PREPARATION_FAILED: .failed
        default: .unknown
        }
    }
}

private extension AttachmentTransferState {
    init(_ value: axc_attachment_transfer_state_t) {
        self = switch value {
        case AXC_ATTACHMENT_TRANSFER_NONE: .none
        case AXC_ATTACHMENT_TRANSFER_UPLOAD_PENDING: .uploadPending
        case AXC_ATTACHMENT_TRANSFER_UPLOADED: .uploaded
        case AXC_ATTACHMENT_TRANSFER_FAILED: .failed
        case AXC_ATTACHMENT_TRANSFER_DOWNLOAD_PENDING: .downloadPending
        case AXC_ATTACHMENT_TRANSFER_DOWNLOADED: .downloaded
        default: .unknown
        }
    }
}

private extension AttachmentStorageState {
    init(_ value: axc_attachment_storage_state_t) {
        self = switch value {
        case AXC_ATTACHMENT_STORAGE_MISSING: .missing
        case AXC_ATTACHMENT_STORAGE_PREPARING: .preparing
        case AXC_ATTACHMENT_STORAGE_AVAILABLE: .available
        case AXC_ATTACHMENT_STORAGE_CORRUPT: .corrupt
        default: .unknown
        }
    }
}

private extension AttachmentMetadataTrust {
    init(_ value: axc_attachment_metadata_trust_t) {
        self = switch value {
        case AXC_ATTACHMENT_METADATA_DECLARED: .declared
        case AXC_ATTACHMENT_METADATA_VERIFIED: .verified
        case AXC_ATTACHMENT_METADATA_MISMATCH: .mismatch
        default: .unknown
        }
    }
}

private extension AttachmentFailureStage {
    init(_ value: axc_attachment_failure_stage_t) {
        self = switch value {
        case AXC_ATTACHMENT_FAILURE_NONE: .none
        case AXC_ATTACHMENT_FAILURE_PREPARATION: .preparation
        case AXC_ATTACHMENT_FAILURE_UPLOAD: .upload
        case AXC_ATTACHMENT_FAILURE_DOWNLOAD: .download
        case AXC_ATTACHMENT_FAILURE_VERIFICATION: .verification
        case AXC_ATTACHMENT_FAILURE_STORAGE: .storage
        default: .unknown
        }
    }
}

private extension AttachmentTransferKind {
    init?(_ value: axc_attachment_transfer_kind_t) {
        switch value {
        case AXC_ATTACHMENT_TRANSFER_UPLOAD: self = .upload
        case AXC_ATTACHMENT_TRANSFER_DOWNLOAD: self = .download
        default: return nil
        }
    }
}

extension AttachmentTransferFailure {
    var cValue: axc_error_t {
        switch self {
        case .transport: AXC_ERROR_TRANSPORT_FAILED
        case .timeout: AXC_ERROR_TIMEOUT
        case .interrupted: AXC_ERROR_INTERRUPTED
        case .internalFailure: AXC_ERROR_INTERNAL
        }
    }
}
