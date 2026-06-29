import Foundation

// MARK: - Shared paths

enum AppSharedPaths {
    private static let applicationSupportDirectoryName = "anotherim"
    private static let dataDirectoryName = "data"
    private static let vaultHeaderFileName = "v"

    static func applicationSupportURL() throws -> URL {
        let fileManager = FileManager.default
        let baseURL: URL

        if
            let appGroupIdentifier = AppSharedConfiguration.appGroupIdentifier,
            let appGroupURL = fileManager.containerURL(forSecurityApplicationGroupIdentifier: appGroupIdentifier)
        // swiftlint:disable:next opening_brace
        {
            baseURL = appGroupURL
        } else {
            baseURL = try legacyApplicationSupportRootURL()
        }

        let url = baseURL.appendingPathComponent(applicationSupportDirectoryName, isDirectory: true)
        try createProtectedDirectory(at: url)
        return url
    }

    static func legacyApplicationSupportURL() throws -> URL {
        try legacyApplicationSupportRootURL()
            .appendingPathComponent(applicationSupportDirectoryName, isDirectory: true)
    }

    static func migrateLegacyApplicationSupportIfNeeded(to destinationURL: URL) throws {
        let fileManager = FileManager.default
        let sourceURL = try legacyApplicationSupportURL()

        guard sourceURL.standardizedFileURL != destinationURL.standardizedFileURL else {
            return
        }
        guard fileManager.fileExists(atPath: sourceURL.path) else {
            return
        }

        try createProtectedDirectory(at: destinationURL)

        let sourceItems = try fileManager.contentsOfDirectory(
            at: sourceURL,
            includingPropertiesForKeys: nil
        )
        for sourceItemURL in sourceItems {
            let destinationItemURL = destinationURL.appendingPathComponent(sourceItemURL.lastPathComponent)
            guard !fileManager.fileExists(atPath: destinationItemURL.path) else {
                continue
            }
            try fileManager.copyItem(at: sourceItemURL, to: destinationItemURL)
        }
    }

    static func dataRootURL(applicationSupportURL: URL) throws -> URL {
        let url = applicationSupportURL.appendingPathComponent(dataDirectoryName, isDirectory: true)
        try createProtectedDirectory(at: url)
        return url
    }

    static func vaultHeaderURL(rootURL: URL) -> URL {
        rootURL.appendingPathComponent(vaultHeaderFileName)
    }

    private static func legacyApplicationSupportRootURL() throws -> URL {
        try FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
    }

    private static func createProtectedDirectory(at url: URL) throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        try? FileManager.default.setAttributes(
            [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
            ofItemAtPath: url.path
        )
    }
}
