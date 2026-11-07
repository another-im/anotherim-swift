import AnotherModels
import Foundation
import Observation

/// An account's own keys: this device (its name, id and key), the account's
/// other devices with their trust, blind trust, and the ways to clear old
/// devices out. Read when it opens and on every change of the account's keys.
@MainActor
@Observable
public final class AccountKeysModel {
    public let account: String
    public let client: SecurityClient
    public private(set) var keys = AccountKeys()
    public private(set) var isLoaded = false
    public private(set) var isWorking = false
    public var error: String?

    public init(account: String, client: SecurityClient) {
        self.account = account
        self.client = client
    }

    /// The other devices on the account's lists now.
    public var devices: [KeyDevice] { keys.devices.filter(\.active).sortedForDisplay() }
    /// The account's devices no list names any more.
    public var inactiveCount: Int { keys.devices.count(where: { !$0.active }) }

    public var ownCode: String? {
        keys.own.fingerprint.isEmpty ? nil : VerificationCode.uri(jid: account, device: keys.own.device, fingerprint: keys.own.fingerprint)
    }

    public func follow() async {
        let changes = client.changes(ChatID(account: account, jid: account))
        await reload()
        for await _ in changes {
            await reload()
        }
    }

    public func reload() async {
        keys = await client.account(account)
        isLoaded = true
    }

    public func setBlindTrust(_ on: Bool) async { await run { await $0.setBlindTrust(self.account, on) } }

    public func rename(_ label: String) async {
        let label = label.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !label.isEmpty, label != keys.own.label else { return }
        await run { await $0.setDeviceLabel(self.account, label) }
    }

    public func setTrust(_ device: KeyDevice, _ choice: TrustChoice) async {
        guard device.isSettable, device.trust.choice != choice || (choice == .trusted && !device.verified) else { return }
        await client.setTrust(ChatID(account: account, jid: account), device.device, choice)
        // Read back here too: a device's page is pushed over the list, whose
        // `.task` (and so `follow`) stops while it is up.
        await reload()
    }

    public func setAll(_ choice: TrustChoice) async {
        for device in devices where device.choices.contains(choice) {
            await setTrust(device, choice)
        }
    }

    public func remove(_ device: KeyDevice) async { await run { try await $0.removeDevice(self.account, device.device) } }
    public func forgetInactive() async { await run { _ = try await $0.forgetInactive(self.account) } }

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

/// The certificates accepted although they did not verify: an account's,
/// or with no account the app's own (sign-in, directory lookups).
@MainActor
@Observable
public final class CertificatesModel {
    public let account: String?
    public let client: SecurityClient
    public private(set) var entries: [AcceptedCertificate] = []
    public private(set) var isLoaded = false
    public var error: String?

    public init(account: String?, client: SecurityClient) {
        self.account = account
        self.client = client
    }

    public func reload() async {
        do {
            entries = try await client.certificates(account).sorted { $0.host < $1.host }
        } catch {
            self.error = error.localizedDescription
        }
        isLoaded = true
    }

    /// The next time the server is connected to, its certificate is checked as any other.
    public func untrust(_ host: String) async {
        do {
            try await client.untrustCertificate(account, host)
        } catch {
            self.error = error.localizedDescription
        }
        await reload()
    }
}

/// The question a refused certificate asks: trust it, ignore errors there
/// for seven days, or leave it. `isDone` once the backend took the answer.
@MainActor
@Observable
public final class CertificatePromptModel {
    public let question: CertificateQuestion
    public let client: SecurityClient
    public private(set) var isWorking = false
    public private(set) var isDone = false
    public var error: String?

    public init(question: CertificateQuestion, client: SecurityClient) {
        self.question = question
        self.client = client
    }

    /// nil: cancel, nothing kept.
    public func answer(_ answer: CertificateAnswer?) async {
        guard !isWorking else { return }
        isWorking = true
        defer { isWorking = false }
        error = nil
        do {
            try await client.answer(question, answer)
            isDone = true
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// A CAPTCHA to answer: the form's answers, the hidden fields riding along
/// as they came. `isDone` once the asker took the answer; a wrong one is
/// `error`, the challenge spent, and the room's own refusal says the rest.
@MainActor
@Observable
public final class CaptchaPromptModel {
    public let question: CaptchaQuestion
    public let client: SecurityClient
    public var answers: [String: [String]]
    public private(set) var isWorking = false
    public private(set) var isDone = false
    public private(set) var error: String?

    public init(question: CaptchaQuestion, client: SecurityClient) {
        self.question = question
        self.client = client
        answers = Dictionary(question.form.fields.map { ($0.variable, $0.values) }, uniquingKeysWith: { first, _ in first })
    }

    /// Every required field answered, and the challenge not spent.
    public var canSend: Bool {
        error == nil && !isWorking && question.form.fields.allSatisfy { field in
            !field.required || field.kind == .hidden || field.kind == .fixed || (answers[field.variable] ?? []).contains { !$0.isEmpty }
        }
    }

    public func send() async {
        guard canSend else { return }
        isWorking = true
        defer { isWorking = false }
        do {
            try await client.answerCaptcha(question, answers)
            isDone = true
        } catch {
            self.error = error.localizedDescription
        }
    }
}
