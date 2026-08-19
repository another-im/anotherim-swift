import AnotherXMPPC
import Foundation
import UniformTypeIdentifiers

struct MessageAttachmentDraft: Codable, Equatable, Identifiable, Sendable {
    let id: UUID
    var storage: AttachmentStorageKey
    let name: String
    let mediaType: String
    let plainByteCount: Int64
    let cipherByteCount: Int64
    let durationMilliseconds: Int64
    let width: UInt32
    let height: UInt32
    let key: Data
    let iv: Data
    let plainSHA256: Data
    let cipherSHA256: Data
    let thumbnailData: Data?
    let thumbnailDataURI: String?
    var remoteURI: String?

    var isImage: Bool {
        mediaType.hasPrefix("image/")
    }

    var isVideo: Bool {
        mediaType.hasPrefix("video/")
    }
}

enum AttachmentStorageKey: Codable, Equatable, Hashable, Sendable {
    case draft(UUID)
    case message(String)
}

struct AttachmentSnapshot: Equatable, Identifiable, Sendable {
    let attachmentID: String
    let remoteURI: String
    let name: String?
    let mediaType: String?
    let thumbnailDataURI: String?
    let plainByteCount: Int64
    let cipherByteCount: Int64
    let durationMilliseconds: Int64
    let width: UInt32
    let height: UInt32
    let cipher: AttachmentCipher
    let disposition: AttachmentDisposition
    let key: Data?
    let iv: Data?
    let plainSHA256: Data?
    let cipherSHA256: Data?

    var id: String {
        attachmentID
    }

    var remoteURL: URL? {
        attachmentSecureHTTPURL(remoteURI)
    }

    var canDecrypt: Bool {
        cipher == .aes256GCM
            && key?.count == Int(AXC_ATTACHMENT_PUBLIC_KEY_SIZE)
            && iv?.count == Int(AXC_ATTACHMENT_PUBLIC_IV_SIZE)
    }
}

enum AttachmentCipher: Equatable, Sendable {
    case aes256GCM
    case unsupported
    case unknown
}

enum AttachmentDisposition: Equatable, Sendable {
    case unspecified
    case attachment
    case inline
    case unknown
}

enum AttachmentPhase: Equatable, Sendable {
    case remote
    case downloading
    case available
    case failed
}

struct AttachmentPresentationState: Equatable, Sendable {
    let phase: AttachmentPhase
    let name: String
    let mediaType: String?
    let byteCount: Int64
    let thumbnailData: Data?

    var isImage: Bool {
        mediaType?.hasPrefix("image/") == true
    }
}

struct AttachmentLocalMetadata: Codable, Equatable, Sendable {
    let name: String
    let mediaType: String
    let byteCount: Int64
    let width: UInt32
    let height: UInt32
    let thumbnailData: Data?

    var presentationState: AttachmentPresentationState {
        AttachmentPresentationState(
            phase: .available,
            name: name,
            mediaType: mediaType,
            byteCount: byteCount,
            thumbnailData: thumbnailData
        )
    }
}

struct AttachmentContent: Sendable {
    let data: Data
    let name: String
    let mediaType: String
}

struct HTTPUploadHeader: Equatable, Sendable {
    let name: String
    let value: String
}

struct HTTPUploadSlot: Equatable, Sendable {
    let operationID: XMPPOperationID
    let putURL: URL
    let getURL: URL
    let headers: [HTTPUploadHeader]
}

func attachmentSnapshots(_ item: axc_message_snapshot_t) -> [AttachmentSnapshot]? {
    guard item.attachment_count > 0 else { return [] }
    guard let attachments = item.attachments else { return nil }

    var snapshots: [AttachmentSnapshot] = []
    snapshots.reserveCapacity(item.attachment_count)
    for index in 0 ..< item.attachment_count {
        let attachment = attachments[index]
        guard let remoteURI = string(attachment.remote_uri) else { return nil }
        let attachmentID = string(attachment.sharing_id) ?? remoteURI
        snapshots.append(AttachmentSnapshot(
            attachmentID: attachmentID,
            remoteURI: remoteURI,
            name: string(attachment.name),
            mediaType: string(attachment.media_type),
            thumbnailDataURI: string(attachment.thumbnail_data_uri),
            plainByteCount: attachment.plain_size,
            cipherByteCount: attachment.cipher_size,
            durationMilliseconds: attachment.has_duration ? attachment.duration_ms : 0,
            width: attachment.has_width ? attachment.width : 0,
            height: attachment.has_height ? attachment.height : 0,
            cipher: AttachmentCipher(attachment.cipher),
            disposition: AttachmentDisposition(attachment.disposition),
            key: attachment.has_key
                ? fixedData(attachment.key, count: Int(AXC_MESSAGE_ATTACHMENT_KEY_SIZE))
                : nil,
            iv: attachment.has_iv
                ? fixedData(attachment.iv, count: Int(AXC_MESSAGE_ATTACHMENT_IV_SIZE))
                : nil,
            plainSHA256: attachment.has_plain_sha256
                ? fixedData(attachment.plain_sha256, count: Int(AXC_MESSAGE_ATTACHMENT_HASH_SIZE))
                : nil,
            cipherSHA256: attachment.has_cipher_sha256
                ? fixedData(attachment.cipher_sha256, count: Int(AXC_MESSAGE_ATTACHMENT_HASH_SIZE))
                : nil
        ))
    }
    return snapshots
}

func httpUploadSlot(_ value: axc_upload_result_t) -> HTTPUploadSlot? {
    guard
        value.operation == AXC_UPLOAD_REQUEST_SLOT,
        value.status == AXC_STATUS_OK,
        let putValue = string(value.put_url),
        let getValue = string(value.get_url),
        let putURL = attachmentSecureHTTPURL(putValue),
        let getURL = attachmentSecureHTTPURL(getValue),
        let headers = httpUploadHeaders(value)
    else {
        return nil
    }
    return HTTPUploadSlot(
        operationID: XMPPOperationID(rawValue: value.operation_id),
        putURL: putURL,
        getURL: getURL,
        headers: headers
    )
}

private func httpUploadHeaders(_ value: axc_upload_result_t) -> [HTTPUploadHeader]? {
    guard value.header_count > 0 else { return [] }
    guard let headers = value.headers else { return nil }

    var copied: [HTTPUploadHeader] = []
    copied.reserveCapacity(value.header_count)
    for index in 0 ..< value.header_count {
        guard
            let name = string(headers[index].name),
            let headerValue = string(headers[index].value)
        else {
            return nil
        }
        copied.append(HTTPUploadHeader(name: name, value: headerValue))
    }
    return copied
}

func attachmentSecureHTTPURL(_ value: String) -> URL? {
    guard
        let url = URL(string: value),
        url.scheme?.lowercased() == "https",
        url.host?.isEmpty == false,
        url.user == nil,
        url.password == nil,
        url.fragment == nil
    else {
        return nil
    }
    return url
}

private func fixedData<T>(_ value: T, count: Int) -> Data {
    var copy = value
    return withUnsafeBytes(of: &copy) { bytes in
        Data(bytes.prefix(count))
    }
}

private extension AttachmentCipher {
    init(_ value: axc_message_attachment_cipher_t) {
        self = switch value {
        case AXC_MESSAGE_ATTACHMENT_CIPHER_AES_256_GCM: .aes256GCM
        case AXC_MESSAGE_ATTACHMENT_CIPHER_UNSUPPORTED: .unsupported
        default: .unknown
        }
    }
}

private extension AttachmentDisposition {
    init(_ value: axc_message_attachment_disposition_t) {
        self = switch value {
        case AXC_MESSAGE_ATTACHMENT_DISPOSITION_UNSPECIFIED: .unspecified
        case AXC_MESSAGE_ATTACHMENT_DISPOSITION_ATTACHMENT: .attachment
        case AXC_MESSAGE_ATTACHMENT_DISPOSITION_INLINE: .inline
        default: .unknown
        }
    }
}

extension AttachmentPresentationState {
    static func remote(_ attachment: AttachmentSnapshot) -> AttachmentPresentationState {
        AttachmentPresentationState(
            phase: .remote,
            name: AttachmentMetadata.name(for: attachment),
            mediaType: AttachmentMetadata.mediaType(for: attachment),
            byteCount: attachment.plainByteCount >= 0
                ? attachment.plainByteCount
                : attachment.cipherByteCount,
            thumbnailData: AttachmentMetadata.thumbnailData(for: attachment)
        )
    }
}

enum AttachmentMetadata {
    static func name(for attachment: AttachmentSnapshot, mediaType: String? = nil) -> String {
        let declared = sanitizedName(attachment.name)
        if let declared {
            return declared
        }
        let remoteName = sanitizedName(attachment.remoteURL?.lastPathComponent)
        if let remoteName, !(remoteName as NSString).pathExtension.isEmpty {
            return remoteName
        }
        let resolvedType = mediaType ?? self.mediaType(for: attachment)
        let fileExtension = resolvedType
            .flatMap { UTType(mimeType: $0) }?
            .preferredFilenameExtension
        return fileExtension.map { "\(attachment.attachmentID).\($0)" }
            ?? "\(attachment.attachmentID).bin"
    }

    static func mediaType(for attachment: AttachmentSnapshot) -> String? {
        if let mediaType = normalizedMediaType(attachment.mediaType) {
            return mediaType
        }
        guard let fileExtension = attachment.remoteURL?.pathExtension, !fileExtension.isEmpty else {
            return nil
        }
        return UTType(filenameExtension: fileExtension)?.preferredMIMEType
    }

    static func thumbnailData(for attachment: AttachmentSnapshot) -> Data? {
        guard
            let value = attachment.thumbnailDataURI,
            value.hasPrefix("data:image/jpeg,")
        else {
            return nil
        }
        return Data(base64Encoded: String(value.dropFirst("data:image/jpeg,".count)))
    }

    static func normalizedMediaType(_ value: String?) -> String? {
        guard let value else { return nil }
        guard !value.contains("\r"), !value.contains("\n") else { return nil }
        let rawValue = value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let normalized = rawValue
            .split(separator: ";", maxSplits: 1, omittingEmptySubsequences: false)[0]
            .trimmingCharacters(in: .whitespaces)
        guard normalized.utf8.count <= Int(AXC_ATTACHMENT_PUBLIC_MEDIA_TYPE_MAX) else {
            return nil
        }
        let parts = normalized.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2, parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy(isMediaTypeByte) }) else {
            return nil
        }
        return normalized
    }

    static func sanitizedName(_ value: String?) -> String? {
        guard let value else { return nil }
        let component = URL(fileURLWithPath: value).lastPathComponent
            .replacingOccurrences(of: "\\", with: "_")
            .replacingOccurrences(of: ":", with: "_")
            .unicodeScalars
            .filter { !CharacterSet.controlCharacters.contains($0) }
            .map(String.init)
            .joined()
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return component.isEmpty ? nil : component
    }

    private static func isMediaTypeByte(_ character: Character) -> Bool {
        character.isASCII
            && (character.isLetter
                || character.isNumber
                || "!#$&^_.+-".contains(character))
    }
}
