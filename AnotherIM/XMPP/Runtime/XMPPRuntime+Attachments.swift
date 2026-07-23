import AnotherXMPPC
import Foundation

extension XMPPRuntime {
    @discardableResult
    func respondToAttachmentTransfer(
        _ response: AttachmentTransferResponse,
        for token: AttachmentTransferToken,
        account: BareJID
    ) throws -> XMPPOperationID {
        let attachmentCString = try TemporaryCString(token.attachmentID)
        return try send(attachmentClientID(for: account), expectsActionResult: false) { action, operationID in
            switch response {
            case .progress(let byteCount):
                return axc_action_make_attachment_transfer_progress(
                    action,
                    operationID,
                    token.transferID,
                    attachmentCString.constPointer,
                    token.generation,
                    byteCount
                )

            case .completed(let byteCount):
                return axc_action_make_attachment_transfer_completed(
                    action,
                    operationID,
                    token.transferID,
                    attachmentCString.constPointer,
                    token.generation,
                    byteCount
                )

            case .failed(let failure):
                return axc_action_make_attachment_transfer_failed(
                    action,
                    operationID,
                    token.transferID,
                    attachmentCString.constPointer,
                    token.generation,
                    failure.cValue
                )

            case .cancelled:
                return axc_action_make_attachment_transfer_cancelled(
                    action,
                    operationID,
                    token.transferID,
                    attachmentCString.constPointer,
                    token.generation
                )
            }
        }
    }

    @discardableResult
    func downloadAttachment(_ attachmentID: String, account: BareJID) throws -> XMPPOperationID {
        let attachmentCString = try TemporaryCString(attachmentID)
        return try send(attachmentClientID(for: account)) { action, operationID in
            axc_action_make_attachment_download(action, operationID, attachmentCString.constPointer)
        }
    }

    @discardableResult
    func exportAttachment(_ attachmentID: String, to destinationURL: URL, account: BareJID) throws -> XMPPOperationID {
        try attachmentPathAction(
            axc_action_make_attachment_export,
            attachmentID: attachmentID,
            fileURL: destinationURL,
            account: account
        )
    }

    @discardableResult
    func setAttachmentThumbnail(_ attachmentID: String, from sourceURL: URL, account: BareJID) throws -> XMPPOperationID {
        try attachmentPathAction(
            axc_action_make_attachment_set_thumbnail,
            attachmentID: attachmentID,
            fileURL: sourceURL,
            account: account
        )
    }

    @discardableResult
    func exportAttachmentThumbnail(_ attachmentID: String, to destinationURL: URL, account: BareJID) throws -> XMPPOperationID {
        try attachmentPathAction(
            axc_action_make_attachment_export_thumbnail,
            attachmentID: attachmentID,
            fileURL: destinationURL,
            account: account
        )
    }

    @discardableResult
    func trimAttachmentCache(to maximumByteCount: UInt64, account: BareJID) throws -> XMPPOperationID {
        try send(attachmentClientID(for: account)) { action, operationID in
            axc_action_make_attachment_trim_cache(action, operationID, maximumByteCount)
        }
    }
}

private extension XMPPRuntime {
    func attachmentPathAction(
        _ factory: (UnsafeMutablePointer<OpaquePointer?>, UInt64, UnsafePointer<CChar>?, UnsafePointer<CChar>?) -> axc_error_t,
        attachmentID: String,
        fileURL: URL,
        account: BareJID
    ) throws -> XMPPOperationID {
        guard fileURL.isFileURL else {
            throw XMPPError.from(code: AXC_ERROR_INVALID_ARGUMENT)
        }
        let attachmentCString = try TemporaryCString(attachmentID)
        let pathCString = try TemporaryCString(fileURL.path)
        return try send(attachmentClientID(for: account)) { action, operationID in
            factory(
                action,
                operationID,
                attachmentCString.constPointer,
                pathCString.constPointer
            )
        }
    }

    func attachmentClientID(for account: BareJID) throws -> XMPPClientID {
        guard let clientID = accountClients[account] else {
            throw XMPPError.from(code: AXC_ERROR_NOT_FOUND)
        }
        return clientID
    }
}
