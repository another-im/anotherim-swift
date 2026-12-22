import CryptoKit
import Foundation

extension AttachmentService {
    /// Who shared the file, as the backend's autofetch rule judges it
    /// (`http download -from`): the account for our own sends, else the
    /// sender as stored (bare in a 1:1, `room/nick` in a group). Without it
    /// the backend refuses every automatic fetch ("no sender named").
    nonisolated static func sender(of message: TackyMessage, account: BareJID, chat: BareJID) -> String {
        if message.isOutgoing { return account.rawValue }
        return message.fromJID.isEmpty ? chat.rawValue : message.fromJID
    }

    /// SHA-256 of a file, base64, read a MiB at a time.
    nonisolated static func sha256(fileAt url: URL) async throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty {
            hasher.update(data: chunk)
        }
        return Data(hasher.finalize()).base64EncodedString()
    }

    nonisolated static func decrypt(fileAt sourceURL: URL, to destinationURL: URL, secret: AttachmentShareSecret) async throws {
        let ciphertext = try Data(contentsOf: sourceURL, options: .mappedIfSafe)
        let plaintext = try AttachmentCipher.open(ciphertext, secret: secret)
        try plaintext.write(to: destinationURL, options: .atomic)
    }

    nonisolated static func encrypt(fileAt sourceURL: URL, to destinationURL: URL, secret: AttachmentShareSecret) async throws {
        let plaintext = try Data(contentsOf: sourceURL, options: .mappedIfSafe)
        let (ciphertext, tag) = try AttachmentCipher.seal(plaintext, secret: secret)
        // two writes: joining them in memory first would hold the file twice
        try ciphertext.write(to: destinationURL)
        let handle = try FileHandle(forWritingTo: destinationURL)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: tag)
    }

    /// The file as it goes up: a picture that says where it was taken is
    /// copied to `scratchURL` without it (`ImageLocation`), its size, and
    /// its type and name when it had to change; anything else as it is.
    nonisolated static func withoutLocation(
        _ picked: PickedAttachment,
        at url: URL,
        scratchURL: URL
    ) throws -> (PickedAttachment, URL) {
        guard picked.isImage, let type = try ImageLocation.removed(fromFileAt: url, to: scratchURL) else { return (picked, url) }
        let size = (try FileManager.default.attributesOfItem(atPath: scratchURL.path)[.size] as? NSNumber)?.int64Value ?? 0
        guard size > 0 else { throw AttachmentHTTPError.invalidSize }
        let mime = type.preferredMIMEType ?? picked.mime
        var name = picked.name
        if mime != picked.mime, let fileExtension = type.preferredFilenameExtension {
            name = (name as NSString).deletingPathExtension + "." + fileExtension
        }
        let cleaned = PickedAttachment(
            id: picked.id,
            source: .file(scratchURL),
            name: name,
            mime: mime,
            size: size,
            caption: picked.caption,
            voiceDurationMilliseconds: picked.voiceDurationMilliseconds,
            temporary: picked.temporary
        )
        return (cleaned, scratchURL)
    }

    /// An https URL with a host and nothing else in it: no user, no
    /// password, no fragment. What a slot's PUT and GET must be.
    nonisolated static func secureURL(_ value: String) -> URL? {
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

    /// The words for the reader of a transfer's failure.
    nonisolated static func message(of error: any Error) -> String {
        if let error = error as? AttachmentHTTPError { return error.localizedDescription }
        if let error = error as? AttachmentCipher.CipherError { return error.localizedDescription }
        if let error = error as? XMPPError { return error.message }
        if let error = error as? TackyError { return XMPPError.from(error).message }
        return error.localizedDescription
    }
}
