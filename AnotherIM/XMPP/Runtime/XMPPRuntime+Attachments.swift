import AnotherXMPPC
import Foundation

struct XMPPAttachmentClientHandle: @unchecked Sendable {
    let pointer: OpaquePointer
}

extension XMPPRuntime {
    func attachmentClientHandle(account: BareJID) throws -> XMPPAttachmentClientHandle {
        XMPPAttachmentClientHandle(
            pointer: try requiredClientPointer(for: try requiredClientID(for: account))
        )
    }

    func setAttachmentRemoteURI(
        _ remoteURI: String,
        attachmentID: String,
        account: BareJID
    ) throws {
        let client = try requiredClientPointer(for: try requiredClientID(for: account))
        let attachment = try TemporaryCString(attachmentID)
        let remote = try TemporaryCString(remoteURI)
        try checkXMPP(
            axc_client_attachment_set_remote_uri(
                client,
                attachment.constPointer,
                remote.constPointer
            )
        )
    }

    func discardAttachment(_ attachmentID: String, account: BareJID) throws {
        let client = try requiredClientPointer(for: try requiredClientID(for: account))
        let attachment = try TemporaryCString(attachmentID)
        try checkXMPP(axc_client_attachment_discard(client, attachment.constPointer))
    }

    func requestHTTPUploadSlot(
        filename: String,
        size: UInt64,
        contentType: String,
        account: BareJID
    ) async throws -> HTTPUploadSlot {
        let clientID = try requiredOnlineAccountClientID(account)
        let filenameCString = try TemporaryCString(filename)
        let contentTypeCString = try TemporaryCString(contentType)
        let operationID = try perform(clientID) { client, operationID in
            axc_client_upload_request_slot(
                client,
                operationID,
                filenameCString.constPointer,
                size,
                contentTypeCString.constPointer
            )
        }
        _ = try await waitForCompletion(operationID, clientID: clientID)
        guard let slot = httpUploadSlots.removeValue(forKey: operationID) else {
            throw XMPPError.from(code: AXC_STATUS_NOT_FOUND)
        }
        return slot
    }
}
