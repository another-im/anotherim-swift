import AnotherXMPPC
import Foundation

extension XMPPRuntime {
    func requestHTTPUploadSlot(
        filename: String,
        size: UInt64,
        contentType: String,
        account: BareJID
    ) async throws -> HTTPUploadSlot {
        let clientID = try requiredOnlineAccountClientID(account)
        let filenameCString = try TemporaryCString(filename)
        let contentTypeCString = try TemporaryCString(contentType)
        let operationID = try send(clientID) { action, operationID in
            axc_action_make_http_upload_request_slot(
                action,
                operationID,
                filenameCString.constPointer,
                size,
                contentTypeCString.constPointer
            )
        }
        defer { httpUploadSlots.removeValue(forKey: operationID) }
        _ = try await waitForCompletion(operationID, clientID: clientID)
        guard let slot = httpUploadSlots[operationID] else {
            throw XMPPError.from(code: AXC_ERROR_INTERNAL)
        }
        return slot
    }
}
