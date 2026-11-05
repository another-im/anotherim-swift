import AnotherModels
import Foundation
import Observation

/// A chat's encryption page: the switch, the peer's devices (or each
/// member's in a room) with their trust, and this device's key to compare.
/// Read when it opens and on every change; a write that fails says why once,
/// in `error`. A trust write is answered by the list on `changes`.
@MainActor
@Observable
public final class ChatSecurityModel {
    /// What the page says first.
    public enum Status: Hashable, Sendable {
        /// The backend has not said whether the chat is encrypted.
        case loading
        /// The chat sends plaintext.
        case disabled
        /// Encryption is on, and no device of theirs is known: nothing can be sent encrypted.
        case noDevices
        /// A key waits for a decision, or changed.
        case review
        case encrypted
    }

    /// A room's member and their devices.
    public struct Member: Identifiable, Hashable, Sendable {
        public var id: String { jid }
        public var jid: String
        public var devices: [KeyDevice]
        public var needsReview: Bool
    }

    public let chat: ChatID
    public let client: SecurityClient
    public private(set) var security = ChatSecurity()
    public private(set) var isLoaded = false
    public private(set) var isWorking = false
    public var error: String?

    public init(chat: ChatID, client: SecurityClient) {
        self.chat = chat
        self.client = client
    }

    public var status: Status {
        guard let encrypted = security.encrypted else { return .loading }
        guard encrypted else { return .disabled }
        if let room = security.room { return room.attention.isEmpty ? .encrypted : .review }
        let active = security.devices.filter(\.active)
        if active.isEmpty { return .noDevices }
        return active.contains(where: \.needsReview) ? .review : .encrypted
    }

    /// The peer's devices on their list now.
    public var devices: [KeyDevice] { security.devices.filter(\.active).sortedForDisplay() }
    /// The peer's devices no list names any more.
    public var inactive: [KeyDevice] { security.devices.filter { !$0.active }.sortedForDisplay() }

    /// A room's members with keys, those who need the user first.
    public var members: [Member] {
        let attention = Set(security.room?.attention ?? [])
        let owners = Dictionary(grouping: security.devices, by: \.owner)
        return (Set(owners.keys).union(attention)).map { jid in
            Member(jid: jid, devices: (owners[jid] ?? []).sortedForDisplay(), needsReview: attention.contains(jid))
        }
        .sorted { ($0.needsReview ? 0 : 1, $0.jid) < ($1.needsReview ? 0 : 1, $1.jid) }
    }

    /// This device's code, for the peer to scan; nil until the account has a key.
    public var ownCode: String? {
        security.own.fingerprint.isEmpty ? nil : VerificationCode.uri(jid: chat.account, device: security.own.device, fingerprint: security.own.fingerprint)
    }

    // MARK: Reading

    public func follow() async {
        let changes = client.changes(chat)
        await reload()
        for await _ in changes {
            await reload()
        }
    }

    public func reload() async {
        security = await client.chat(chat)
        isLoaded = true
    }

    // MARK: Writing

    public func setEncrypted(_ on: Bool) async { await run { try await $0.setEncrypted(self.chat, on) } }
    public func setMode(_ mode: EncryptionMode) async { await run { try await $0.setMode(self.chat, mode) } }
    public func resetSessions() async { await run { try await $0.resetSessions(self.chat) } }

    public func setTrust(_ device: KeyDevice, _ choice: TrustChoice) async {
        // A key trusted blindly is trusted again by the user's own word.
        guard device.isSettable, device.trust.choice != choice || (choice == .trusted && !device.verified) else { return }
        await client.setTrust(ChatID(account: chat.account, jid: device.owner), device.device, choice)
        // Read back here too: a device's page is pushed over the list, whose
        // `.task` (and so `follow`) stops while it is up.
        await reload()
    }

    /// Every changeable device not there yet; a keyless one is left out of Trust.
    public func setAll(_ choice: TrustChoice) async {
        for device in devices where device.choices.contains(choice) {
            await setTrust(device, choice)
        }
    }

    public func acceptKey(_ device: KeyDevice) async {
        guard !device.newFingerprint.isEmpty else { return }
        await run { try await $0.acceptKey(ChatID(account: self.chat.account, jid: device.owner), device.device, device.newFingerprint) }
    }

    /// Hold a scanned or pasted code against the peer's devices: each one
    /// whose key it names is trusted; nothing else is touched.
    @discardableResult
    public func verify(code: String) async -> Verification {
        guard let parsed = VerificationCode.parse(code) else { return .noMatch }
        guard parsed.jid == chat.jid.lowercased() else { return .someoneElse }
        let matching = security.devices.filter { $0.isSettable && $0.hasKey && parsed.keys[$0.device] == VerificationCode.clean($0.fingerprint) }
        for device in matching {
            await setTrust(device, .trusted)
        }
        return matching.isEmpty ? .noMatch : .verified(matching.count)
    }

    private func run(_ body: @escaping (SecurityClient) async throws -> Void) async {
        guard !isWorking else { return }
        isWorking = true
        defer { isWorking = false }
        do {
            try await body(client)
        } catch is CancellationError {
            return
        } catch {
            self.error = error.localizedDescription
        }
        await reload()
    }
}
