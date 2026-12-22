import Foundation

// The records of `AttachmentService`'s uploads, out of its file for its
// length: one per file on its way, from the tray's staging or Send's.
extension AttachmentService {
    struct UploadKey: Hashable, Sendable {
        let account: BareJID
        let id: String
    }

    struct Upload {
        var pending: PendingUpload
        let picked: PickedAttachment
        /// Sent attached to the file (XEP-0367) when it goes out on its own.
        var caption: String?
        /// The message it answers (XEP-0461), carried as the caption is.
        var replyTo: String?
        /// with no sound, or hidden as a spoiler: kept for the retry
        var options = ChatSendOptions()
        let createdAt: Date
        /// Kept once it succeeded: its value is what went up, for Send.
        var task: Task<Uploaded, any Error>?
        /// Set while the file waits in a composer's tray, uploaded ahead of
        /// Send (`stage`): its progress goes there, not to the chat's list,
        /// and the file is the tray's.
        var report: (@Sendable (PendingUpload) -> Void)?
    }

    /// A file on the upload service, not yet sent.
    struct Uploaded {
        let picked: PickedAttachment
        let url: String
        let thumb: AttachmentThumbnail?
        /// The plaintext's SHA-256, base64; nil for an encrypted share.
        let hash: String?

        var encrypted: Bool {
            url.hasPrefix("aesgcm://")
        }
    }

    /// A slot in the clear for a file staged ahead of Send: it is not put up, it goes at Send.
    struct ClearBeforeSend: Error {}

    /// A file in an album, by what went up.
    static func albumFile(_ file: Uploaded) -> TackyTypes.AlbumFile {
        TackyTypes.AlbumFile(
            hash: file.hash,
            mime: file.picked.mime,
            name: file.picked.name,
            size: .number(Double(file.picked.size)),
            thumb: file.thumb?.dataURI,
            thumbHeight: file.thumb?.height,
            thumbWidth: file.thumb?.width,
            url: file.url
        )
    }
}
