import Foundation

// MARK: - History between the account's devices (https://ns.another.im/history/0)

extension TackyAPI {
    func historyStatus(_ acc: String) async throws -> TackyTypes.HistoryStatus {
        try await backend.call(TackyWire.History.status(acc: acc))
    }

    func historyDevices(_ acc: String) async throws -> [TackyTypes.HistoryDevice] {
        try await backend.call(TackyWire.History.devices(acc: acc))
    }

    /// Ask the verified devices now, `jid`'s chat first.
    func historyAsk(_ acc: String, jid: String? = nil) async {
        await backend.tell(TackyWire.History.ask(acc: acc, jid: jid))
    }
}
