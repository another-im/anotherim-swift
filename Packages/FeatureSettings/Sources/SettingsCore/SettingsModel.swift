import AnotherModels
import Foundation
import Observation

/// The app-wide settings the screens show and change. Each change goes to
/// the client as it is made; the auto-lock, which the backend may refuse,
/// goes back to what it was when it is.
@MainActor
@Observable
public final class SettingsModel {
    /// `0` is off; the rest are the Qt client's choices.
    public static let autolockChoices = [0, 60, 300, 900]

    public var privacy: PrivacySettings {
        didSet { if privacy != oldValue { write { await $0.setPrivacy(self.privacy) } } }
    }

    public var appearance: Appearance {
        didSet { client.setAppearance(appearance) }
    }

    public var chatAutofocus: Bool {
        didSet { client.setChatAutofocus(chatAutofocus) }
    }

    /// Limits outside `AttachmentSettings.limits` are brought inside it.
    public var attachments: AttachmentSettings {
        didSet {
            let limits = AttachmentSettings.limits
            let clamped = AttachmentSettings(
                automaticDownload: attachments.automaticDownload,
                accessFromFiles: attachments.accessFromFiles,
                wifiLimitMegabytes: attachments.wifiLimitMegabytes.clamped(to: limits),
                cellularLimitMegabytes: attachments.cellularLimitMegabytes.clamped(to: limits)
            )
            if clamped != attachments {
                attachments = clamped
            } else if attachments != oldValue {
                write { await $0.setAttachments(self.attachments) }
            }
        }
    }

    /// Nil until the backend has said.
    public private(set) var autolock: Int?
    /// Whether the app's PIN is on; nil until read.
    public private(set) var pinEnabled: Bool?
    /// The last change the backend refused, in its words.
    public var error: String?

    public let biometry: Biometry?
    public let presenceKey: PresenceKey
    public let versions: (app: String, backend: String)

    private let client: SettingsClient
    /// The last write, for the tests to wait on.
    private(set) var pending: Task<Void, Never>?

    public init(client: SettingsClient) {
        self.client = client
        privacy = client.privacy()
        appearance = client.appearance()
        chatAutofocus = client.chatAutofocus()
        attachments = client.attachments()
        biometry = client.biometry()
        presenceKey = client.presenceKey()
        versions = client.versions()
    }

    /// Read what only the backend knows. An auto-lock the backend did not
    /// say stays unknown (the picker off), not "Never".
    public func load() async {
        pinEnabled = await client.pinEnabled()
        guard let seconds = await client.autolock() else { return }
        autolock = Self.autolockChoices.contains(seconds) ? seconds : 0
    }

    public func setAutolock(_ seconds: Int) async {
        let previous = autolock
        autolock = seconds
        if let refusal = await client.setAutolock(seconds) {
            autolock = previous
            error = refusal
        }
    }

    /// The PIN was set or changed (the new-PIN screen is done): read it again.
    public func pinChanged() async {
        pinEnabled = await client.pinEnabled()
    }

    /// Turn the PIN off: the system's prompt confirms it first. A cancel
    /// leaves it on and says nothing.
    public func turnPinOff() async {
        if let refusal = await client.clearPin(), !refusal.isEmpty {
            error = refusal
        }
        pinEnabled = await client.pinEnabled()
    }

    public func lockNow() async {
        await client.lockNow()
    }

    public func exportLogs() async throws -> URL? {
        try await client.exportLogs()
    }

    public func deleteLogs() async throws {
        try await client.deleteLogs()
    }

    public func exportBackup(passphrase: String, passwords: Bool) async throws -> URL {
        try await client.exportBackup(passphrase, passwords)
    }

    private func write(_ change: @escaping @MainActor (SettingsClient) async -> Void) {
        let client = client
        pending = Task { await change(client) }
    }
}

private extension Int {
    func clamped(to range: ClosedRange<Int>) -> Int {
        Swift.min(Swift.max(self, range.lowerBound), range.upperBound)
    }
}
