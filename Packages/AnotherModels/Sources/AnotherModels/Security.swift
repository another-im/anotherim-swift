import AnotherFormat
import Foundation

/// What a person may decide about a device's key; the backend alone makes one compromised.
public enum TrustChoice: String, CaseIterable, Hashable, Sendable {
    case trusted, undecided, untrusted
}

/// One OMEMO device of a contact, of a room's member, or of our own account.
public struct KeyDevice: Identifiable, Hashable, Sendable {
    /// What the backend makes of the device's key.
    public enum Trust: Hashable, Sendable {
        case trusted, undecided, untrusted
        /// Its key changed under us; nothing but accepting the new one clears it.
        case compromised

        /// A row's `trust`, and `pending`: a refusal made before the key came,
        /// which the backend keeps and applies to the key, so it is the trust shown.
        public init(wire: String, pending: String = "") {
            switch pending.isEmpty ? wire : pending {
            case "trusted", "blind": self = .trusted
            case "untrusted": self = .untrusted
            case "compromised": self = .compromised
            default: self = .undecided
            }
        }

        /// The choice it answers to; nil for a compromised device.
        public var choice: TrustChoice? {
            switch self {
            case .trusted: .trusted
            case .undecided: .undecided
            case .untrusted: .untrusted
            case .compromised: nil
            }
        }
    }

    public var id: String { "\(owner)#\(device)" }
    /// Whose device it is (bare).
    public var owner: String
    public var device: Int
    /// The name it gives itself; "" when none.
    public var label: String
    /// Its identity key, hex; "" while no key has been seen.
    public var fingerprint: String
    /// On its owner's device list as last read.
    public var active: Bool
    public var trust: Trust
    /// Trusted by the user's own word, not by blind trust.
    public var verified: Bool
    /// The key it claims now, when that changed; "" otherwise.
    public var newFingerprint: String
    /// When a message of it last decrypted here.
    public var lastActive: Date?
    /// The OMEMO versions it speaks (`v2`, `legacy`); empty while not known.
    public var versions: [String] = []

    public init(
        owner: String, device: Int, label: String = "", fingerprint: String = "", active: Bool = true, trust: Trust = .undecided,
        verified: Bool = false, newFingerprint: String = "", lastActive: Date? = nil
    ) {
        (self.owner, self.device, self.label, self.fingerprint, self.active) = (owner, device, label, fingerprint, active)
        (self.trust, self.verified, self.newFingerprint, self.lastActive) = (trust, verified, newFingerprint, lastActive)
    }

    /// Until its key is in, the backend refuses to trust it.
    public var hasKey: Bool { !fingerprint.isEmpty }

    /// What its picker offers: no Trust for a key nobody has seen.
    public var choices: [TrustChoice] { hasKey ? TrustChoice.allCases : [.undecided, .untrusted] }

    public var isSettable: Bool { trust != .compromised }

    /// It waits for the user: undecided, or its key changed.
    public var needsReview: Bool { active && (trust == .undecided || trust == .compromised || !newFingerprint.isEmpty) }
}

/// This device, as the account's OMEMO identity.
public struct OwnDevice: Hashable, Sendable {
    /// 0 until the account has an identity (after its first connect).
    public var device: Int
    /// "" until the account has an identity.
    public var fingerprint: String
    /// The name it publishes; "" for the client's name.
    public var label: String

    public init(device: Int = 0, fingerprint: String = "", label: String = "") {
        (self.device, self.fingerprint, self.label) = (device, fingerprint, label)
    }
}

/// Which OMEMO versions a chat writes in.
public enum EncryptionMode: String, CaseIterable, Hashable, Sendable {
    /// OMEMO 2 where a device speaks it, OMEMO 0.3 elsewhere.
    case auto
    /// OMEMO 2 alone.
    case modern
    /// OMEMO 0.3 alone.
    case legacy
}

/// What OMEMO can do in a room.
public struct RoomEncryption: Hashable, Sendable {
    /// Why a room cannot carry OMEMO.
    public enum Obstacle: String, Hashable, Sendable {
        /// The room has not said what it is yet.
        case unknown
        case notMembersOnly = "not_members_only"
        case anonymous
    }

    /// A member a send could not be encrypted to, and why (the wire's word).
    public struct Unreachable: Hashable, Sendable {
        public var jid: String
        public var reason: String

        public init(jid: String, reason: String) {
            (self.jid, self.reason) = (jid, reason)
        }
    }

    /// Empty when the room can carry OMEMO.
    public var obstacles: [Obstacle]
    public var mode: EncryptionMode?
    /// The member list is not the room's whole word (some lists refused, or not asked yet).
    public var partialMembers: Bool
    /// Members encrypted to.
    public var memberCount: Int
    /// Members whose keys need the user, by bare address.
    public var attention: [String]
    /// Those who stopped the last send.
    public var unreachable: [Unreachable]

    public init(
        obstacles: [Obstacle] = [], mode: EncryptionMode? = .auto, partialMembers: Bool = false, memberCount: Int = 0,
        attention: [String] = [], unreachable: [Unreachable] = []
    ) {
        (self.obstacles, self.mode, self.partialMembers, self.memberCount) = (obstacles, mode, partialMembers, memberCount)
        (self.attention, self.unreachable) = (attention, unreachable)
    }

    public var eligible: Bool { obstacles.isEmpty }
}

/// A chat's encryption: the switch, the keys it is encrypted to, and ours.
public struct ChatSecurity: Hashable, Sendable {
    /// Messages go out encrypted; nil until the backend said.
    public var encrypted: Bool?
    /// The peer's devices, or every member's in a room.
    public var devices: [KeyDevice]
    public var own: OwnDevice
    public var room: RoomEncryption?

    public init(encrypted: Bool? = nil, devices: [KeyDevice] = [], own: OwnDevice = OwnDevice(), room: RoomEncryption? = nil) {
        (self.encrypted, self.devices, self.own, self.room) = (encrypted, devices, own, room)
    }
}

/// An account's own keys: this device, the others, and blind trust.
public struct AccountKeys: Hashable, Sendable {
    public var own: OwnDevice
    /// The account's other devices; this one is left out.
    public var devices: [KeyDevice]
    /// New keys are trusted until the user decides otherwise.
    public var blindTrust: Bool

    public init(own: OwnDevice = OwnDevice(), devices: [KeyDevice] = [], blindTrust: Bool = false) {
        (self.own, self.devices, self.blindTrust) = (own, devices, blindTrust)
    }
}

/// A server certificate that did not verify, waiting for the user's word.
public struct CertificateQuestion: Identifiable, Hashable, Sendable {
    /// Whose connection met it.
    public enum Scope: String, Hashable, Sendable {
        case account, registration, app
    }

    /// Why it did not verify.
    public enum Reason: String, Hashable, Sendable {
        case selfSigned = "self_signed", unknownIssuer = "unknown_issuer", expired, notYetValid = "not_yet_valid"
        case hostnameMismatch = "hostname_mismatch", revoked, other

        public init(wire: String) { self = Reason(rawValue: wire) ?? .other }
    }

    public var id: String { "\(scope.rawValue)|\(account)|\(host)|\(sha256)" }
    public var scope: Scope
    /// The account; the domain signed up at for `.registration`; "" for `.app`.
    public var account: String
    /// One of the account's file transfers met it, not its connection.
    public var isTransfer: Bool
    public var host: String
    public var reason: Reason
    /// The leaf's SHA-256, AB:CD:…
    public var sha256: String
    public var subject: String
    public var issuer: String
    public var validFrom: Date?
    public var validUntil: Date?
    /// The server had a pinned certificate, and this is another.
    public var changed: Bool
    public var previousSha256: String
    /// The seven days of ignoring errors there are over.
    public var exceptionEnded: Bool

    public init(
        scope: Scope = .account, account: String = "", isTransfer: Bool = false, host: String, reason: Reason = .other, sha256: String,
        subject: String = "", issuer: String = "", validFrom: Date? = nil, validUntil: Date? = nil, changed: Bool = false,
        previousSha256: String = "", exceptionEnded: Bool = false
    ) {
        (self.scope, self.account, self.isTransfer, self.host, self.reason, self.sha256) = (scope, account, isTransfer, host, reason, sha256)
        (self.subject, self.issuer, self.validFrom, self.validUntil) = (subject, issuer, validFrom, validUntil)
        (self.changed, self.previousSha256, self.exceptionEnded) = (changed, previousSha256, exceptionEnded)
    }
}

/// The user's word on a `CertificateQuestion`.
public enum CertificateAnswer: Hashable, Sendable {
    /// Pin exactly this certificate for the server.
    case trust
    /// Accept any certificate there that fails, for seven days.
    case ignoreErrors
}

/// A server whose certificate was accepted although it did not verify.
public struct AcceptedCertificate: Identifiable, Hashable, Sendable {
    public var id: String { host }
    public var host: String
    /// The pinned certificate's SHA-256; "" when none is pinned.
    public var sha256: String
    /// The end of an "ignore errors"; nil when there is none.
    public var ignoreUntil: Date?
    public var ignoreEnded: Bool

    public init(host: String, sha256: String = "", ignoreUntil: Date? = nil, ignoreEnded: Bool = false) {
        (self.host, self.sha256, self.ignoreUntil, self.ignoreEnded) = (host, sha256, ignoreUntil, ignoreEnded)
    }
}

/// Encryption keys and certificates. A key's owner is named as a chat with
/// them (`ChatID(account:, jid: owner)`), so one call serves a contact, a
/// room's member and the account itself. A trust write is answered by the
/// list that comes back on `changes`; a refused write throws in the
/// server's words. `account: nil` for certificates is the app's own list.
public struct SecurityClient: Sendable {
    public var chat: @MainActor @Sendable (_ chat: ChatID) async -> ChatSecurity
    /// Something about the chat's keys changed; with the account's own address, about the account's.
    public var changes: @MainActor @Sendable (_ chat: ChatID) -> AsyncStream<Void>
    public var setEncrypted: @MainActor @Sendable (_ chat: ChatID, _ on: Bool) async throws -> Void
    public var setMode: @MainActor @Sendable (_ chat: ChatID, _ mode: EncryptionMode) async throws -> Void
    public var setTrust: @MainActor @Sendable (_ owner: ChatID, _ device: Int, _ choice: TrustChoice) async -> Void
    /// Take the key a compromised device claims now, if it is still `fingerprint`.
    public var acceptKey: @MainActor @Sendable (_ owner: ChatID, _ device: Int, _ fingerprint: String) async throws -> Void
    /// New sessions with every device of the peer; trust is untouched.
    public var resetSessions: @MainActor @Sendable (_ chat: ChatID) async throws -> Void

    public var account: @MainActor @Sendable (_ account: String) async -> AccountKeys
    public var setBlindTrust: @MainActor @Sendable (_ account: String, _ on: Bool) async -> Void
    public var setDeviceLabel: @MainActor @Sendable (_ account: String, _ label: String) async -> Void
    /// Take one of the account's other devices off its lists and delete its keys.
    public var removeDevice: @MainActor @Sendable (_ account: String, _ device: Int) async throws -> Void
    /// Delete the keys of the account's devices no list names any more; how many.
    public var forgetInactive: @MainActor @Sendable (_ account: String) async throws -> Int

    public var certificates: @MainActor @Sendable (_ account: String?) async throws -> [AcceptedCertificate]
    public var untrustCertificate: @MainActor @Sendable (_ account: String?, _ host: String) async throws -> Void
    /// The certificate question to ask now, nil when none; the next follows each answer.
    public var questions: @MainActor @Sendable () -> AsyncStream<CertificateQuestion?>
    /// Answer the question; nil closes it with nothing kept.
    public var answer: @MainActor @Sendable (_ question: CertificateQuestion, _ answer: CertificateAnswer?) async throws -> Void
    /// The CAPTCHA to answer now, nil when none.
    public var captchas: @MainActor @Sendable () -> AsyncStream<CaptchaQuestion?>
    /// Send the answers; nil forgets the challenge unanswered. A wrong answer throws.
    public var answerCaptcha: @MainActor @Sendable (_ question: CaptchaQuestion, _ answers: [String: [String]]?) async throws -> Void

    public init(
        chat: @escaping @MainActor @Sendable (ChatID) async -> ChatSecurity,
        changes: @escaping @MainActor @Sendable (ChatID) -> AsyncStream<Void>,
        setEncrypted: @escaping @MainActor @Sendable (ChatID, Bool) async throws -> Void,
        setMode: @escaping @MainActor @Sendable (ChatID, EncryptionMode) async throws -> Void,
        setTrust: @escaping @MainActor @Sendable (ChatID, Int, TrustChoice) async -> Void,
        acceptKey: @escaping @MainActor @Sendable (ChatID, Int, String) async throws -> Void,
        resetSessions: @escaping @MainActor @Sendable (ChatID) async throws -> Void,
        account: @escaping @MainActor @Sendable (String) async -> AccountKeys,
        setBlindTrust: @escaping @MainActor @Sendable (String, Bool) async -> Void,
        setDeviceLabel: @escaping @MainActor @Sendable (String, String) async -> Void,
        removeDevice: @escaping @MainActor @Sendable (String, Int) async throws -> Void,
        forgetInactive: @escaping @MainActor @Sendable (String) async throws -> Int,
        certificates: @escaping @MainActor @Sendable (String?) async throws -> [AcceptedCertificate],
        untrustCertificate: @escaping @MainActor @Sendable (String?, String) async throws -> Void,
        questions: @escaping @MainActor @Sendable () -> AsyncStream<CertificateQuestion?>,
        answer: @escaping @MainActor @Sendable (CertificateQuestion, CertificateAnswer?) async throws -> Void,
        captchas: @escaping @MainActor @Sendable () -> AsyncStream<CaptchaQuestion?> = { AsyncStream { $0.finish() } },
        answerCaptcha: @escaping @MainActor @Sendable (CaptchaQuestion, [String: [String]]?) async throws -> Void = { _, _ in }
    ) {
        (self.chat, self.changes, self.setEncrypted, self.setMode, self.setTrust, self.acceptKey) = (chat, changes, setEncrypted, setMode, setTrust, acceptKey)
        (self.resetSessions, self.account, self.setBlindTrust, self.setDeviceLabel) = (resetSessions, account, setBlindTrust, setDeviceLabel)
        (self.removeDevice, self.forgetInactive, self.certificates, self.untrustCertificate) = (removeDevice, forgetInactive, certificates, untrustCertificate)
        (self.questions, self.answer, self.captchas, self.answerCaptcha) = (questions, answer, captchas, answerCaptcha)
    }
}

/// A CAPTCHA (XEP-0158): a room, or our server, asking us to prove we are
/// a person before it lets us in. A proof of work the backend solves by
/// itself and never asks.
public struct CaptchaQuestion: Identifiable, Equatable, Sendable {
    /// The challenge's id, what the answer names.
    public var id: String
    public var account: String
    /// Who asks: the room's or the server's address.
    public var asker: String
    /// The words the challenge came with, "" for none.
    public var text: String
    public var form: DataForm

    public init(id: String, account: String, asker: String, text: String = "", form: DataForm) {
        (self.id, self.account, self.asker, self.text, self.form) = (id, account, asker, text, form)
    }
}
