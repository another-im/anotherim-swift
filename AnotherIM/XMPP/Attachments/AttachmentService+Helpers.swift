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
}
