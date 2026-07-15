import Foundation

// MARK: - Shared paths
enum AppSharedPaths {
    private static let applicationSupportDirectoryName = "anotherim"
    private static let storageGeneration = "pure-c-v1"
    private static let storageGenerationFileName = "storage-generation"
    private static let vaultHeaderFileName = "vault-header"
    private static let accountsDatabaseFileName = "accounts.sqlite3"
    private static let accountsDirectoryName = "accounts"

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
            baseURL = try fileManager.url(
                for: .applicationSupportDirectory,
                in: .userDomainMask,
                appropriateFor: nil,
                create: true
            )
        }

        let url = baseURL.appendingPathComponent(applicationSupportDirectoryName, isDirectory: true)
        try createProtectedDirectory(at: url)
        return url
    }

    @discardableResult
    static func prepareCurrentStorage(applicationSupportURL: URL) throws -> Bool {
        let fileManager = FileManager.default
        let markerURL = applicationSupportURL.appendingPathComponent(storageGenerationFileName)
        let currentGeneration = try? String(contentsOf: markerURL, encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines)

        guard currentGeneration != storageGeneration else {
            try createProtectedDirectory(at: accountsRootURL(applicationSupportURL: applicationSupportURL))
            return false
        }

        if fileManager.fileExists(atPath: applicationSupportURL.path) {
            let items = try fileManager.contentsOfDirectory(
                at: applicationSupportURL,
                includingPropertiesForKeys: nil
            )
            for item in items {
                try fileManager.removeItem(at: item)
            }
        }

        try createProtectedDirectory(at: applicationSupportURL)
        try storageGeneration.write(to: markerURL, atomically: true, encoding: .utf8)
        try protectItem(at: markerURL)
        try createProtectedDirectory(at: accountsRootURL(applicationSupportURL: applicationSupportURL))
        return true
    }

    static func vaultHeaderURL(applicationSupportURL: URL) -> URL {
        applicationSupportURL.appendingPathComponent(vaultHeaderFileName)
    }

    static func accountsDatabaseURL(applicationSupportURL: URL) -> URL {
        applicationSupportURL.appendingPathComponent(accountsDatabaseFileName)
    }

    static func accountsRootURL(applicationSupportURL: URL) throws -> URL {
        let url = applicationSupportURL.appendingPathComponent(accountsDirectoryName, isDirectory: true)
        try createProtectedDirectory(at: url)
        return url
    }

    private static func createProtectedDirectory(at url: URL) throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        try protectItem(at: url)
    }

    private static func protectItem(at url: URL) throws {
        try FileManager.default.setAttributes(
            [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
            ofItemAtPath: url.path
        )
    }
}
