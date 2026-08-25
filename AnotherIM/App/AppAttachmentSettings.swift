import Foundation

struct AppAttachmentSettings: Equatable {
    static let minimumLimitMegabytes = 1
    static let maximumLimitMegabytes = 100

    var automaticDownload: Bool
    var accessFromFiles: Bool
    var wifiLimitMegabytes: Int
    var cellularLimitMegabytes: Int

    static func load(from defaults: UserDefaults = .standard) -> AppAttachmentSettings {
        AppAttachmentSettings(
            automaticDownload: AppSettingsDefaults.value(
                forKey: Keys.automaticDownload,
                defaultValue: true,
                defaults: defaults
            ),
            accessFromFiles: AppSettingsDefaults.value(
                forKey: Keys.accessFromFiles,
                defaultValue: true,
                defaults: defaults
            ),
            wifiLimitMegabytes: limit(
                forKey: Keys.wifiLimitMegabytes,
                defaultValue: 32,
                defaults: defaults
            ),
            cellularLimitMegabytes: limit(
                forKey: Keys.cellularLimitMegabytes,
                defaultValue: 5,
                defaults: defaults
            )
        )
    }

    func save(to defaults: UserDefaults = .standard) {
        defaults.set(automaticDownload, forKey: Keys.automaticDownload)
        defaults.set(accessFromFiles, forKey: Keys.accessFromFiles)
        defaults.set(wifiLimitMegabytes, forKey: Keys.wifiLimitMegabytes)
        defaults.set(cellularLimitMegabytes, forKey: Keys.cellularLimitMegabytes)
    }

    var automaticDownloadPolicy: AttachmentAutomaticDownloadPolicy {
        AttachmentAutomaticDownloadPolicy(
            enabled: automaticDownload,
            wifiMaximumByteCount: bytes(megabytes: wifiLimitMegabytes),
            cellularMaximumByteCount: bytes(megabytes: cellularLimitMegabytes)
        )
    }
}

private extension AppAttachmentSettings {
    enum Keys {
        static let automaticDownload = "mediaAutodownload"
        static let accessFromFiles = "accessMediaFromFiles"
        static let wifiLimitMegabytes = "fileLimitForWifi"
        static let cellularLimitMegabytes = "fileLimitForMobileData"
    }

    static func limit(
        forKey key: String,
        defaultValue: Int,
        defaults: UserDefaults
    ) -> Int {
        let value: Int = AppSettingsDefaults.value(
            forKey: key,
            defaultValue: defaultValue,
            defaults: defaults
        )
        return min(
            max(value, minimumLimitMegabytes),
            maximumLimitMegabytes
        )
    }

    func bytes(megabytes: Int) -> Int64 {
        Int64(megabytes) * 1024 * 1024
    }
}
