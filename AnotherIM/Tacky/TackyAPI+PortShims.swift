import Foundation

// Calls the features ported from master name a row by its id (libtacky 1.3's
// way), on the 1.2 API whose wire already takes `id`. Dropped once the
// backend port (branch port/libtacky) gives them.

extension TackyAPI {
    func messageRawXML(_ acc: String, chat: String, id: String) async throws -> String {
        try await backend.request(TackyWire.Message.rawXml(acc: acc, chat: chat, id: id)).stringValue
    }

    func messageMarkOwnRead(_ acc: String, chat: String, id: String) async {
        await backend.tell(TackyWire.Message.markOwnRead(acc: acc, chat: chat, id: id))
    }

    func messageMarkDisplayed(_ acc: String, chat: String, id: String) async {
        await backend.tell(TackyWire.Message.markDisplayed(acc: acc, chat: chat, id: id))
    }
}
