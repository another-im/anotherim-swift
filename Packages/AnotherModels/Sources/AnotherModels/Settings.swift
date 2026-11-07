import Foundation

/// Light, dark, or as the system is.
public enum Appearance: String, CaseIterable, Sendable {
    case system, light, dark
}

/// Link previews (XEP-0511, libtacky's `link_previews`): none, others'
/// shown, or ours attached too (this device fetches the page, as opening it would).
public enum LinkPreviews: String, CaseIterable, Sendable {
    case never, sender, always
}

/// What the app tells others, and whom it hears from.
public struct PrivacySettings: Equatable, Sendable {
    public var deliveryReceipts: Bool
    public var typingStatus: Bool
    public var messagesFromStrangers: Bool
    public var callsFromStrangers: Bool
    public var linkPreviews: LinkPreviews

    public init(deliveryReceipts: Bool, typingStatus: Bool, messagesFromStrangers: Bool, callsFromStrangers: Bool, linkPreviews: LinkPreviews = .sender) {
        (self.deliveryReceipts, self.typingStatus, self.messagesFromStrangers, self.callsFromStrangers, self.linkPreviews) =
            (deliveryReceipts, typingStatus, messagesFromStrangers, callsFromStrangers, linkPreviews)
    }
}

/// Which files download by themselves, and up to what size.
public struct AttachmentSettings: Equatable, Sendable {
    /// Megabytes a limit may be set to.
    public static let limits = 1...100

    public var automaticDownload: Bool
    /// Received files show in the Files app.
    public var accessFromFiles: Bool
    public var wifiLimitMegabytes: Int
    public var cellularLimitMegabytes: Int

    public init(automaticDownload: Bool, accessFromFiles: Bool, wifiLimitMegabytes: Int, cellularLimitMegabytes: Int) {
        (self.automaticDownload, self.accessFromFiles, self.wifiLimitMegabytes, self.cellularLimitMegabytes) =
            (automaticDownload, accessFromFiles, wifiLimitMegabytes, cellularLimitMegabytes)
    }
}

/// The key that opens the messages only with the person present.
public enum PresenceKey: Sendable {
    /// The Secure Enclave's.
    case hardware
    /// A software key (the simulator).
    case software
    /// The device has no passcode to ask for: none.
    case noPasscode
}

/// The app-wide settings, as the settings screens need them.
public struct SettingsClient: Sendable {
    public var privacy: @MainActor @Sendable () -> PrivacySettings
    public var setPrivacy: @MainActor @Sendable (PrivacySettings) async -> Void
    public var appearance: @MainActor @Sendable () -> Appearance
    public var setAppearance: @MainActor @Sendable (Appearance) -> Void
    /// The keyboard comes up when a chat opens.
    public var chatAutofocus: @MainActor @Sendable () -> Bool
    public var setChatAutofocus: @MainActor @Sendable (Bool) -> Void
    public var attachments: @MainActor @Sendable () -> AttachmentSettings
    public var setAttachments: @MainActor @Sendable (AttachmentSettings) async -> Void
    /// The auto-lock delay in force, in seconds (0 is off); nil when it cannot be read.
    public var autolock: @MainActor @Sendable () async -> Int?
    /// The error text, or nil.
    public var setAutolock: @MainActor @Sendable (Int) async -> String?
    public var lockNow: @MainActor @Sendable () async -> Void
    /// Whether the app's own PIN is on (the person chose it).
    public var pinEnabled: @MainActor @Sendable () async -> Bool
    /// Turn the app's PIN off, after the system's prompt: the error text,
    /// empty when the person cancelled, nil when done.
    public var clearPin: @MainActor @Sendable () async -> String?
    /// Face ID, Touch ID or Optic ID when the device has it set up for this app.
    public var biometry: @MainActor @Sendable () -> Biometry?
    public var presenceKey: @MainActor @Sendable () -> PresenceKey
    /// The app's version and build, and the backend's.
    public var versions: @MainActor @Sendable () -> (app: String, backend: String)
    /// A file of the app's logs to share; nil when there are none.
    public var exportLogs: @MainActor @Sendable () async throws -> URL?
    /// The install as one XEP-0227 backup (`storage export`), sealed under the passphrase; the file to save.
    public var exportBackup: @MainActor @Sendable (_ passphrase: String, _ passwords: Bool) async throws -> URL
    public var deleteLogs: @MainActor @Sendable () async throws -> Void

    public init(
        privacy: @escaping @MainActor @Sendable () -> PrivacySettings,
        setPrivacy: @escaping @MainActor @Sendable (PrivacySettings) async -> Void,
        appearance: @escaping @MainActor @Sendable () -> Appearance,
        setAppearance: @escaping @MainActor @Sendable (Appearance) -> Void,
        chatAutofocus: @escaping @MainActor @Sendable () -> Bool,
        setChatAutofocus: @escaping @MainActor @Sendable (Bool) -> Void,
        attachments: @escaping @MainActor @Sendable () -> AttachmentSettings,
        setAttachments: @escaping @MainActor @Sendable (AttachmentSettings) async -> Void,
        autolock: @escaping @MainActor @Sendable () async -> Int?,
        setAutolock: @escaping @MainActor @Sendable (Int) async -> String?,
        lockNow: @escaping @MainActor @Sendable () async -> Void,
        pinEnabled: @escaping @MainActor @Sendable () async -> Bool = { false },
        clearPin: @escaping @MainActor @Sendable () async -> String? = { nil },
        biometry: @escaping @MainActor @Sendable () -> Biometry?,
        presenceKey: @escaping @MainActor @Sendable () -> PresenceKey,
        versions: @escaping @MainActor @Sendable () -> (app: String, backend: String),
        exportLogs: @escaping @MainActor @Sendable () async throws -> URL?,
        deleteLogs: @escaping @MainActor @Sendable () async throws -> Void,
        exportBackup: @escaping @MainActor @Sendable (String, Bool) async throws -> URL = { _, _ in URL(fileURLWithPath: "/dev/null") }
    ) {
        self.privacy = privacy
        self.setPrivacy = setPrivacy
        self.appearance = appearance
        self.setAppearance = setAppearance
        self.chatAutofocus = chatAutofocus
        self.setChatAutofocus = setChatAutofocus
        self.attachments = attachments
        self.setAttachments = setAttachments
        self.autolock = autolock
        self.setAutolock = setAutolock
        self.lockNow = lockNow
        self.pinEnabled = pinEnabled
        self.clearPin = clearPin
        self.biometry = biometry
        self.presenceKey = presenceKey
        self.versions = versions
        self.exportLogs = exportLogs
        self.deleteLogs = deleteLogs
        self.exportBackup = exportBackup
    }
}
