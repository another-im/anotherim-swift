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
