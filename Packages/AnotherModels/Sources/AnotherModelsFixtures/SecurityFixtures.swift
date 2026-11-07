import AnotherFormat
import AnotherModels
import Foundation

private struct SecurityRefusal: LocalizedError {
    let errorDescription: String?
}

public extension Fixtures {
    /// A key's fingerprint made from a seed: 64 hex characters.
    static func fingerprint(_ seed: Int) -> String {
        (0..<8).map { String(format: "%08x", UInt32(truncatingIfNeeded: (seed &+ $0) &* 2_654_435_761)) }.joined()
    }

    /// A certificate the backend refused, for the prompt's screenshots.
    static let certificateQuestion = CertificateQuestion(
        account: account, host: "example.org", reason: .selfSigned,
        sha256: (0..<32).map { String(format: "%02X", ($0 * 37) % 256) }.joined(separator: ":"),
        subject: "CN=example.org", issuer: "CN=example.org",
        validFrom: now.addingTimeInterval(-86400 * 200), validUntil: now.addingTimeInterval(86400 * 165)
    )

    /// A room's CAPTCHA: a hidden field, a picture's answer to type.
    static let captchaQuestion = CaptchaQuestion(
        id: "c1", account: account, asker: "hike@rooms.x.org",
        text: "Your messages to hike@rooms.x.org are being blocked. To unblock them, visit the page.",
        form: DataForm(title: "CAPTCHA", fields: [
            FormField(variable: "FORM_TYPE", kind: .hidden, values: ["urn:xmpp:captcha"]),
            FormField(variable: "challenge", kind: .hidden, values: ["c1"]),
            FormField(variable: "ocr", kind: .text, label: "Enter the text you see", required: true)
        ])
    )
}

extension SecurityClient {
    /// Keys in memory. A 1:1's peer has a verified device, an undecided one,
    /// one whose key changed, one without a key yet and an inactive one; a
    /// room's members have theirs, bob's waiting; the account has two other
    /// devices and an inactive one. Accepting a key on `.invalid` is refused.
    /// `question`: the certificate asked about at once, if any.
    @MainActor
    // swiftlint:disable:next function_body_length
    public static func fixture(question: CertificateQuestion? = nil) -> SecurityClient {
        final class Store: @unchecked Sendable {
            var chats: [ChatID: ChatSecurity] = [:]
            var accounts: [String: AccountKeys] = [:]
            var certificates: [String: [AcceptedCertificate]] = [
                Fixtures.account: [
                    AcceptedCertificate(host: "upload.example.org", sha256: Fixtures.certificateQuestion.sha256),
                    AcceptedCertificate(host: "example.org", ignoreUntil: Fixtures.now.addingTimeInterval(86400 * 5))
                ],
                "": [AcceptedCertificate(host: "sso.example.net", ignoreUntil: Fixtures.now.addingTimeInterval(-86400), ignoreEnded: true)]
            ]
            var question: CertificateQuestion?
            var ticks: [AsyncStream<Void>.Continuation] = []
            var asked: [AsyncStream<CertificateQuestion?>.Continuation] = []

            func tick() { ticks.forEach { $0.yield() } }
        }
        let store = Store()
        store.question = question
        let own = OwnDevice(device: 1_234_567, fingerprint: Fixtures.fingerprint(1), label: "iPhone")

        func devices(of owner: String, seed: Int) -> [KeyDevice] {
            [
                KeyDevice(owner: owner, device: 100 + seed, label: "Phone", fingerprint: Fixtures.fingerprint(seed * 10 + 1), trust: .trusted, verified: true),
                KeyDevice(owner: owner, device: 200 + seed, label: "Laptop", fingerprint: Fixtures.fingerprint(seed * 10 + 2)),
                KeyDevice(owner: owner, device: 300 + seed, fingerprint: Fixtures.fingerprint(seed * 10 + 3), trust: .compromised, newFingerprint: Fixtures.fingerprint(seed * 10 + 4)),
                KeyDevice(owner: owner, device: 400 + seed, label: "Tablet"),
                KeyDevice(owner: owner, device: 500 + seed, label: "Old phone", fingerprint: Fixtures.fingerprint(seed * 10 + 5), active: false, trust: .untrusted)
            ]
        }

        func make(_ chat: ChatID) -> ChatSecurity {
            let row = Fixtures.chats.first { $0.id == chat }
            guard row?.isRoom == true else {
                return ChatSecurity(encrypted: row?.encrypted ?? true, devices: devices(of: chat.jid, seed: 1), own: own)
            }
            let alice = KeyDevice(owner: Fixtures.alice.jid, device: 11, label: "Pixel", fingerprint: Fixtures.fingerprint(21), trust: .trusted)
            let bob = KeyDevice(owner: Fixtures.bob.jid, device: 12, fingerprint: Fixtures.fingerprint(22))
            return ChatSecurity(
                encrypted: true, devices: [alice, bob], own: own,
                room: RoomEncryption(memberCount: 3, attention: [Fixtures.bob.jid], unreachable: [.init(jid: "carol@example.net", reason: "no_devices")])
            )
        }
        func get(_ chat: ChatID) -> ChatSecurity {
            if let kept = store.chats[chat] { return kept }
            let made = make(chat)
            store.chats[chat] = made
            return made
        }
        func keys(_ account: String) -> AccountKeys {
            if let kept = store.accounts[account] { return kept }
            let made = AccountKeys(own: own, devices: [
                KeyDevice(owner: account, device: 7_654_321, label: "Mac", fingerprint: Fixtures.fingerprint(31), trust: .trusted, verified: true, lastActive: Fixtures.now),
                KeyDevice(owner: account, device: 2_345_678, label: "Firefox", fingerprint: Fixtures.fingerprint(32), lastActive: Fixtures.now.addingTimeInterval(-86400 * 9)),
                KeyDevice(owner: account, device: 3_456_789, fingerprint: Fixtures.fingerprint(33), active: false)
            ])
            store.accounts[account] = made
            return made
        }
        /// Every list a device of `owner` is on, changed alike.
        func eachDevice(of owner: ChatID, _ device: Int, _ body: (inout KeyDevice) -> Void) {
            for (chat, var security) in store.chats {
                for index in security.devices.indices where security.devices[index].owner == owner.jid && security.devices[index].device == device {
                    body(&security.devices[index])
                }
                store.chats[chat] = security
            }
            if owner.jid == owner.account, var account = store.accounts[owner.account] {
                for index in account.devices.indices where account.devices[index].device == device { body(&account.devices[index]) }
                store.accounts[owner.account] = account
            }
            store.tick()
        }

        return SecurityClient(
            chat: { get($0) },
            changes: { _ in
                let (stream, continuation) = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))
                store.ticks.append(continuation)
                return stream
            },
            setEncrypted: { chat, on in
                var security = get(chat)
                if on, security.room?.eligible == false { throw SecurityRefusal(errorDescription: "Anyone may join this group, so its readers are not known.") }
                security.encrypted = on
                store.chats[chat] = security
                store.tick()
            },
            setMode: { chat, mode in
                store.chats[chat] = get(chat)
                store.chats[chat]?.room?.mode = mode
                store.tick()
            },
            setTrust: { owner, device, choice in
                eachDevice(of: owner, device) { key in
                    key.trust = KeyDevice.Trust(wire: choice.rawValue)
                    key.verified = choice == .trusted
                }
                for (chat, security) in store.chats where security.room != nil {
                    let waiting = Set(security.devices.filter(\.needsReview).map(\.owner))
                    store.chats[chat]?.room?.attention = security.room?.attention.filter(waiting.contains) ?? []
                }
            },
            acceptKey: { owner, device, fingerprint in
                guard !owner.jid.hasSuffix(".invalid") else { throw SecurityRefusal(errorDescription: "The device now claims another key than the one shown.") }
                eachDevice(of: owner, device) { key in
                    key.fingerprint = fingerprint
                    key.newFingerprint = ""
                    key.trust = .undecided
                }
            },
            resetSessions: { chat in
                guard !get(chat).devices.isEmpty else { throw SecurityRefusal(errorDescription: "No device of theirs is known.") }
            },
            account: { keys($0) },
            setBlindTrust: { account, on in
                var kept = keys(account)
                kept.blindTrust = on
                store.accounts[account] = kept
                store.tick()
            },
            setDeviceLabel: { account, label in
                var kept = keys(account)
                kept.own.label = label
                store.accounts[account] = kept
                store.tick()
            },
            removeDevice: { account, device in
                var kept = keys(account)
                kept.devices.removeAll { $0.device == device }
                store.accounts[account] = kept
                store.tick()
            },
            forgetInactive: { account in
                var kept = keys(account)
                let gone = kept.devices.filter { !$0.active }.count
                kept.devices.removeAll { !$0.active }
                store.accounts[account] = kept
                store.tick()
                return gone
            },
            certificates: { account in store.certificates[account ?? ""] ?? [] },
            untrustCertificate: { account, host in store.certificates[account ?? "", default: []].removeAll { $0.host == host } },
            questions: {
                let (stream, continuation) = AsyncStream.makeStream(of: CertificateQuestion?.self, bufferingPolicy: .bufferingNewest(1))
                continuation.yield(store.question)
                store.asked.append(continuation)
                return stream
            },
            answer: { question, answer in
                let key = question.scope == .app ? "" : question.account
                switch answer {
                case .trust: store.certificates[key, default: []].append(AcceptedCertificate(host: question.host, sha256: question.sha256))
                case .ignoreErrors: store.certificates[key, default: []].append(AcceptedCertificate(host: question.host, ignoreUntil: Fixtures.now.addingTimeInterval(86400 * 7)))
                case nil: break
                }
                store.question = nil
                store.asked.forEach { $0.yield(nil) }
            }
        )
    }
}
