import Foundation

struct AttachmentSendTransaction: Codable, Equatable, Sendable {
    enum Phase: String, Codable, Sendable {
        case uploading
        case submitting
    }

    static let currentVersion = 1

    let version: Int
    let localID: String
    let account: String
    let dialogJID: String
    let createdAt: Date
    var body: String?
    var attachments: [MessageAttachmentDraft]
    var phase: Phase

    init(
        localID: String,
        account: BareJID,
        dialogJID: BareJID,
        body: String?,
        attachments: [MessageAttachmentDraft]
    ) {
        version = Self.currentVersion
        self.localID = localID
        self.account = account.rawValue
        self.dialogJID = dialogJID.rawValue
        createdAt = Date()
        self.body = body
        self.attachments = attachments
        phase = .uploading
    }

    func matches(
        account: BareJID,
        dialogJID: BareJID,
        attachments: [MessageAttachmentDraft]
    ) -> Bool {
        version == Self.currentVersion
            && self.account == account.rawValue
            && self.dialogJID == dialogJID.rawValue
            && self.attachments.count == attachments.count
            && zip(self.attachments, attachments).allSatisfy { stored, supplied in
                stored.hasSamePayload(as: supplied)
            }
    }
}

private extension MessageAttachmentDraft {
    func hasSamePayload(as other: MessageAttachmentDraft) -> Bool {
        id == other.id
            && name == other.name
            && mediaType == other.mediaType
            && plainByteCount == other.plainByteCount
            && cipherByteCount == other.cipherByteCount
            && durationMilliseconds == other.durationMilliseconds
            && width == other.width
            && height == other.height
            && key == other.key
            && iv == other.iv
            && plainSHA256 == other.plainSHA256
            && cipherSHA256 == other.cipherSHA256
            && thumbnailData == other.thumbnailData
            && thumbnailDataURI == other.thumbnailDataURI
    }
}
