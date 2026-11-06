import AnotherModels
import Foundation

extension SettingsClient {
    /// The app-wide settings in `AppEnvironment` and the app's defaults.
    @MainActor
    static func live(_ env: AppEnvironment) -> SettingsClient {
        SettingsClient(
            privacy: {
                let settings = env.privacySettings
                return PrivacySettings(
                    deliveryReceipts: settings.deliveryReceipts,
                    typingStatus: settings.typingStatus,
                    messagesFromStrangers: settings.messagesFromUnknown,
                    callsFromStrangers: settings.callsFromUnknown,
                    linkPreviews: LinkPreviews(rawValue: settings.linkPreviews) ?? .sender
                )
            },
            setPrivacy: { new in
                let old = env.privacySettings
                if new.deliveryReceipts != old.deliveryReceipts { await env.setDeliveryReceiptsEnabled(new.deliveryReceipts) }
                if new.typingStatus != old.typingStatus { await env.setTypingStatusEnabled(new.typingStatus) }
                if new.messagesFromStrangers != old.messagesFromUnknown { await env.setMessagesFromUnknownEnabled(new.messagesFromStrangers) }
                if new.callsFromStrangers != old.callsFromUnknown { await env.setCallsFromUnknownEnabled(new.callsFromStrangers) }
                if new.linkPreviews.rawValue != old.linkPreviews { await env.setLinkPreviews(new.linkPreviews.rawValue) }
            },
            // The key LiveRoot's @AppStorage reads, so a change shows at once.
            appearance: { UserDefaults.standard.string(forKey: Appearance.key).flatMap(Appearance.init) ?? .system },
            setAppearance: { UserDefaults.standard.set($0.rawValue, forKey: Appearance.key) },
            chatAutofocus: { env.interfaceSettings.chatAutofocus },
            setChatAutofocus: { env.setChatAutofocusEnabled($0) },
            attachments: {
                let settings = env.attachmentSettings
                return AttachmentSettings(
                    automaticDownload: settings.automaticDownload,
                    accessFromFiles: settings.accessFromFiles,
                    wifiLimitMegabytes: settings.wifiLimitMegabytes,
                    cellularLimitMegabytes: settings.cellularLimitMegabytes
                )
            },
            setAttachments: { new in
                let old = env.attachmentSettings
                if new.automaticDownload != old.automaticDownload { await env.setAttachmentAutomaticDownloadEnabled(new.automaticDownload) }
                if new.accessFromFiles != old.accessFromFiles { env.setAttachmentAccessFromFilesEnabled(new.accessFromFiles) }
                if new.wifiLimitMegabytes != old.wifiLimitMegabytes { await env.setAttachmentWifiDownloadLimit(new.wifiLimitMegabytes) }
                if new.cellularLimitMegabytes != old.cellularLimitMegabytes { await env.setAttachmentCellularDownloadLimit(new.cellularLimitMegabytes) }
            },
            autolock: { try? await env.api().storageLockInfo().autolockSeconds },
            setAutolock: { await env.setAutolock(seconds: $0) },
            lockNow: { await env.lock() },
            pinEnabled: { await env.hasChosenPin() },
            clearPin: { await env.clearPin() },
            biometry: { deviceBiometry() },
            presenceKey: {
                guard env.presence.isAvailable() else { return .noPasscode }
                return env.presence.isHardwareBacked() ? .hardware : .software
            },
            versions: { (app: AppVersion.version, backend: AppVersion.tacky) },
            exportLogs: { try await env.exportLogURL() },
            deleteLogs: { try await env.clearLogs() },
            exportBackup: { passphrase, passwords in
                let stamp = Date.now.formatted(.iso8601.year().month().day())
                // A folder of its own: an earlier copy of the day stays until this one is made.
                let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let url = folder.appendingPathComponent("another.im-\(stamp).aimbak")
                do {
                    _ = try await env.api().backend.call(TackyWire.Storage.export(path: url.path, format: .sealed, passphrase: passphrase, passwords: passwords))
                } catch {
                    throw XMPPError.from(error)
                }
                return url
            }
        )
    }
}
