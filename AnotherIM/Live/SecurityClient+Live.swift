import AnotherModels
import Combine
import Foundation

private struct SecurityRefusal: LocalizedError {
    let errorDescription: String?
}

extension SecurityClient {
    /// Keys and certificates over the backend. A chat's keys are its trust
    /// list (a room's names each member's devices) with `omemo is_enabled`
    /// or a room's `room_status` and mode; the account's own are the trust
    /// list of its own address without this device. Everything is read again
    /// on the OMEMO events, on a room's and when the account is ready (the
    /// OMEMO store comes with the session); a page that starts listening has
    /// the backend repeat its state (`omemo pull`). The certificate question
    /// is the environment's pending one.
    @MainActor
    // swiftlint:disable:next function_body_length
    static func live(_ env: AppEnvironment) -> SecurityClient {
        func api() throws -> TackyAPI { try env.api() }

        func throwing<T>(_ body: () async throws -> T) async throws -> T {
            do { return try await body() } catch { throw XMPPError.from(error) }
        }

        /// This device; `rows`: the account's own trust list, when read.
        func own(_ account: String, rows: [OmemoTrustRow]) async -> OwnDevice {
            guard let api = try? api() else { return OwnDevice() }
            let device = (try? await api.omemoDeviceID(account)) ?? 0
            let fingerprint = (try? await api.omemoOwnFingerprint(account)) ?? ""
            // The label our OMEMO 2 list carries; while that is off, the one set_device_label kept.
            var label = rows.first { $0.device == device }?.label ?? ""
            if label.isEmpty, device != 0 {
                label = (try? await api.omemoDeviceLabel(account, jid: account, device: device)) ?? ""
            }
            return OwnDevice(device: device, fingerprint: fingerprint, label: label)
        }

        func isRoom(_ chat: ChatID, _ api: TackyAPI) async -> Bool {
            let entries = (try? await api.chatList(chat.account)) ?? []
            if let entry = entries.first(where: { ChatEntry.stripJoin($0.jid).lowercased() == chat.jid.lowercased() }) { return entry.isRoom }
            return ((try? await api.bookmarksGet(chat.account)) ?? []).contains { $0.jid.lowercased() == chat.jid.lowercased() }
        }

        func room(_ chat: ChatID, _ api: TackyAPI) async -> (Bool, RoomEncryption)? {
            guard let status = try? await api.omemoRoomStatus(chat.account, jid: chat.jid) else { return nil }
            let mode = (try? await api.omemoMode(chat.account, jid: chat.jid)).flatMap { EncryptionMode(rawValue: $0.rawValue) }
            return (status.enabled, RoomEncryption(
                obstacles: status.reasons.map { RoomEncryption.Obstacle(rawValue: $0) ?? .unknown }, mode: mode,
                partialMembers: !status.memberList.isEmpty && status.memberList != "complete", memberCount: status.members.count,
                attention: status.members.filter(\.attention).map { $0.jid.lowercased() },
                unreachable: status.unreachable.map { RoomEncryption.Unreachable(jid: $0.jid, reason: $0.reason) }
            ))
        }

        return SecurityClient(
            chat: { chat in
                guard let api = try? api() else { return ChatSecurity() }
                let rows = (try? await api.omemoTrustList(chat.account, jid: chat.jid)) ?? []
                var security = ChatSecurity(own: await own(chat.account, rows: []))
                if await isRoom(chat, api) {
                    let status = await room(chat, api)
                    security.encrypted = status?.0
                    security.room = status?.1 ?? RoomEncryption(obstacles: [.unknown], mode: nil)
                    security.devices = rows.map { KeyDevice($0, owner: $0.jid) }
                } else {
                    security.encrypted = try? await api.omemoIsEnabled(chat.account, jid: chat.jid)
                    security.devices = rows.map { KeyDevice($0, owner: chat.jid.lowercased()) }
                }
                return security
            },
            changes: { chat in
                AsyncStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
                    let task = Task { @MainActor in
                        guard let runtime = try? env.xmppRuntime() else { return continuation.finish() }
                        let events = await runtime.events()
                        await runtime.api.omemoPull(chat.account, jid: chat.jid)
                        for await event in events where event.account?.rawValue == chat.account {
                            if Self.concerns(event.kind, chat) { continuation.yield() }
                        }
                        continuation.finish()
                    }
                    continuation.onTermination = { _ in task.cancel() }
                }
            },
            setEncrypted: { chat, on in
                try await throwing { _ = try await api().omemoSetEnabledChecked(chat.account, jid: chat.jid, enabled: on) }
            },
            setMode: { chat, mode in
                try await throwing { try await api().omemoSetMode(chat.account, jid: chat.jid, mode: TackyTypes.OmemoMode(wire: mode.rawValue)) }
            },
            setTrust: { owner, device, choice in
                await (try? api())?.omemoTrust(owner.account, jid: owner.jid, device: device, state: choice.rawValue)
            },
            acceptKey: { owner, device, fingerprint in
                try await throwing { try await api().omemoAcceptIdentity(owner.account, jid: owner.jid, device: device, fingerprint: fingerprint) }
            },
            resetSessions: { chat in
                try await throwing { _ = try await api().omemoResetSessions(chat.account, jid: chat.jid) }
            },
            account: { account in
                guard let api = try? api() else { return AccountKeys() }
                let rows = (try? await api.omemoTrustList(account, jid: account)) ?? []
                let mine = await own(account, rows: rows)
                return AccountKeys(
                    own: mine,
                    devices: rows.filter { $0.device != mine.device }.map { KeyDevice($0, owner: account.lowercased()) },
                    blindTrust: (try? await api.omemoBlindTrust(account)) ?? false
                )
            },
            setBlindTrust: { account, on in await (try? api())?.omemoSetBlindTrust(account, enabled: on) },
            setDeviceLabel: { account, label in await (try? api())?.omemoSetDeviceLabel(account, label: label) },
            removeDevice: { account, device in
                let wipe = try await throwing { try await api().omemoWipeOwnDevice(account, device: device) }
                if !wipe.ok { throw SecurityRefusal(errorDescription: String(localized: "The device could not be removed.")) }
            },
            forgetInactive: { account in
                try await throwing { try await api().omemoForgetInactive(account, jid: account) }
            },
            certificates: { account in
                let entries = try await throwing {
                    if let account { return try await api().accountCertificates(account) }
                    return try await api().settingCertificates()
                }
                return entries.map { entry in
                    AcceptedCertificate(
                        host: entry.host, sha256: entry.sha256,
                        ignoreUntil: entry.ignoreUntil > 0 ? Date(timeIntervalSince1970: TimeInterval(entry.ignoreUntil)) : nil, ignoreEnded: entry.expired
                    )
                }
            },
            untrustCertificate: { account, host in
                try await throwing {
                    if let account { try await api().accountUntrustCertificate(account, host: host) } else { try await api().settingUntrustCertificate(host: host) }
                }
            },
            questions: {
                AsyncStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
                    let task = Task { @MainActor in
                        for await pending in env.$pendingCertificate.values { continuation.yield(pending.map(CertificateQuestion.init)) }
                        continuation.finish()
                    }
                    continuation.onTermination = { _ in task.cancel() }
                }
            },
            answer: { question, answer in
                // The question on screen is the pending one; an answer to an older one goes nowhere.
                guard env.pendingCertificate?.id == question.id else { return }
                switch answer {
                case .trust: try await throwing { try await env.trustPendingCertificate() }
                case .ignoreErrors: try await throwing { try await env.ignorePendingCertificate() }
                case nil: env.dismissPendingCertificate()
                }
            }
        )
    }

    /// Whether an event may change a chat's keys (or with the account's own
    /// address, the account's). A room's trust list names its members, so
    /// any key event of the account counts.
    private static func concerns(_ kind: XMPPEventKind, _ chat: ChatID) -> Bool {
        switch kind {
        case .omemoTrustList, .omemoTrustChanged, .omemoFingerprintChanged, .omemoEnabled, .omemoBlindTrust, .omemoIdentityReady: return true

        case .connectionState(let state):
            if case .ready = state { return true }
            return false

        case .room(let event): return event.room.lowercased() == chat.jid.lowercased()
        default: return false
        }
    }
}

extension KeyDevice {
    /// A trust list's row, of `owner`'s device.
    init(_ row: OmemoTrustRow, owner: String) {
        self.init(
            owner: owner, device: row.device, label: row.label, fingerprint: row.fingerprint, active: row.active,
            trust: Trust(wire: row.trust, pending: row.pending), verified: row.verified, newFingerprint: row.newFingerprint,
            lastActive: row.lastActive > 0 ? Date(timeIntervalSince1970: TimeInterval(row.lastActive)) : nil
        )
    }
}

extension CertificateQuestion {
    init(_ certificate: UntrustedCertificate) {
        func date(_ seconds: Int64) -> Date? { seconds > 0 ? Date(timeIntervalSince1970: TimeInterval(seconds)) : nil }
        self.init(
            scope: Scope(rawValue: certificate.scope.rawValue) ?? .account, account: certificate.account, isTransfer: certificate.source == "https",
            host: certificate.host, reason: Reason(wire: certificate.reason), sha256: certificate.sha256, subject: certificate.subject,
            issuer: certificate.issuer, validFrom: date(certificate.notBefore), validUntil: date(certificate.notAfter), changed: certificate.changed,
            previousSha256: certificate.previousSha256, exceptionEnded: certificate.exceptionEnded
        )
    }
}
