import AnotherFormat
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
        let captchas = CaptchaQueue()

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
            },
            captchas: { captchas.stream(env) },
            answerCaptcha: { question, answers in
                let api = try api()
                guard let answers else {
                    // Spent already (answered, refused) or still out: forgotten either way.
                    if captchas.drop(question.account, question.asker) {
                        await api.backend.notify(TackyWire.Captcha.cancel(acc: question.account, id: question.id))
                    }
                    return
                }
                let multi = Set(question.form.fields.filter(\.kind.isMulti).map(\.variable))
                var values = TackyArgs()
                for (variable, list) in answers {
                    values[variable] = multi.contains(variable) ? .array(list.map(JSONValue.string)) : .string(list.first ?? "")
                }
                do {
                    _ = try await api.backend.request(TackyWire.Captcha.answer(acc: question.account, id: question.id, values: values))
                } catch {
                    // Spent: the room's refusal of the join follows, and ends it here.
                    captchas.spend(question.account, question.asker)
                    throw XMPPError.from(error)
                }
                _ = captchas.drop(question.account, question.asker)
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
        versions = row.profiles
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

/// The CAPTCHAs to answer (`captcha <Challenge>`), oldest first, one per
/// account and asker: one asking again replaces its last. A challenge goes
/// once answered or cancelled, when the room lets us in anyway, the join
/// fails or ends (a refused answer's stays, to say so, until closed), or
/// the stream goes (the backend forgets them with it). Only a known
/// asker's (our server, a room we are joining) is asked.
/// ponytail: anyone else's is left unasked (anotherim-js shows a quiet
/// notice for them); the backend's 15 minutes end it.
@MainActor
private final class CaptchaQueue {
    private struct Entry {
        var question: CaptchaQuestion
        var spent = false
    }

    private var entries: [Entry] = [] { didSet { for watcher in watchers.values { watcher.yield(entries.first?.question) } } }
    private var watchers: [UUID: AsyncStream<CaptchaQuestion?>.Continuation] = [:]
    private var listening: Task<Void, Never>?

    func stream(_ env: AppEnvironment) -> AsyncStream<CaptchaQuestion?> {
        AsyncStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            let id = UUID()
            watchers[id] = continuation
            continuation.yield(entries.first?.question)
            if listening == nil { listening = Task { await self.listen(env) } }
            continuation.onTermination = { [weak self] _ in Task { @MainActor in self?.watchers[id] = nil } }
        }
    }

    private func listen(_ env: AppEnvironment) async {
        guard let runtime = try? env.xmppRuntime() else { listening = nil; return }
        for await event in await runtime.events() {
            let account = event.account?.rawValue ?? ""
            switch event.kind {
            case .captchaChallenge(let challenge) where challenge.known:
                let question = CaptchaQuestion(
                    id: challenge.id, account: challenge.acc, asker: AppPushThread.bareJID(challenge.from),
                    text: challenge.text, form: Self.form(challenge.form, media: challenge.media)
                )
                entries.removeAll { $0.question.account == question.account && $0.question.asker == question.asker }
                entries.append(Entry(question: question))

            case .room(.joined(let room, _)), .room(.left(let room, _, _, _)):
                _ = drop(account, room)

            case .room(.error(let room, _)):
                entries.removeAll { $0.question.account == account && $0.question.asker == AppPushThread.bareJID(room) && !$0.spent }

            case .disconnected:
                entries.removeAll { $0.question.account == account }

            default:
                continue
            }
        }
        listening = nil
    }

    /// Whether it was still to answer.
    func drop(_ account: String, _ asker: String) -> Bool {
        let asker = AppPushThread.bareJID(asker)
        let was = entries.contains { $0.question.account == account && $0.question.asker == asker && !$0.spent }
        entries.removeAll { $0.question.account == account && $0.question.asker == asker }
        return was
    }

    func spend(_ account: String, _ asker: String) {
        guard let index = entries.firstIndex(where: { $0.question.account == account && $0.question.asker == asker }) else { return }
        entries[index].spent = true
    }

    private static func form(_ wire: TackyTypes.DataForm, media: [String: TackyTypes.AdhocStageMedia]) -> AnotherFormat.DataForm {
        AnotherFormat.DataForm(title: wire.title ?? "", instructions: wire.instructions ?? "", fields: wire.fields.map { field in
            let variable = field.var ?? ""
            return FormField(
                variable: variable, kind: FormField.Kind(field.type), label: field.label, description: field.desc ?? "",
                required: field.required, values: field.value,
                options: (field.options ?? []).map { FormField.Option(label: $0.label ?? "", value: $0.value ?? "") },
                media: media[variable]?.data.flatMap { Data(base64Encoded: $0) }
            )
        })
    }
}
