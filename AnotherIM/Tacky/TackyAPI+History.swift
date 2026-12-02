import Foundation

// MARK: - History between the account's devices (https://ns.another.im/history/0)

extension TackyAPI {
    func historyStatus(_ acc: String) async throws -> TackyTypes.HistoryStatus {
        try await backend.call(TackyWire.History.status(acc: acc))
    }

    func historyDevices(_ acc: String) async throws -> [TackyTypes.HistoryDevice] {
        try await backend.call(TackyWire.History.devices(acc: acc))
    }

    func historyAllow(_ acc: String, device: Int) async throws {
        _ = try await backend.call(TackyWire.History.allow(acc: acc, device: device))
    }

    func historyDeny(_ acc: String, device: Int) async throws {
        _ = try await backend.call(TackyWire.History.deny(acc: acc, device: device))
    }

    /// Ask the verified devices now, `jid`'s chat first.
    func historyAsk(_ acc: String, jid: String? = nil) async {
        await backend.tell(TackyWire.History.ask(acc: acc, jid: jid))
    }
}
