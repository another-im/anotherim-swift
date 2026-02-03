import Foundation
import UIKit

enum Const {
    // App
    static var appVersion: String {
        let info = Bundle.main.infoDictionary
        let appVersion = info?["CFBundleShortVersionString"] as? String ?? "Unknown"
        let appBuild = info?[kCFBundleVersionKey as String] as? String ?? "Unknown"
        let gitInfo = BuildGitInfo.displayString
        return "v \(appVersion) build \(appBuild) (\(gitInfo))"
    }

    static var appName: String {
        Bundle.main.bundleIdentifier ?? "another.im"
    }

    static var openSourceUrlString: String {
        "https://dev.narayana.im/anotherim/another-im-ios"
    }

    static var appstoreId: String {
        "6737611571"
    }

    static var appstoreReviewUrlString: String {
        "https://apps.apple.com/app/id\(appstoreId)?action=write-review"
    }

    static var supportConversationId: String {
        "support@another.im"
    }

    // Trusted servers
    enum TrustedServers: String {
        case narayana = "narayana.im"
        case conversations = "conversations.im"
    }

    // Limit for video for sharing
    static let videoDurationLimit = 60.0

    // Grid size for gallery preview (3 in a row)
    // static let galleryGridSize = UIScreen.main.bounds.width / 3

    // Size for map preview for location messages
    // static let mapPreviewSize = UIScreen.main.bounds.width * 0.5

    // Size for attachment preview
    // static let attachmentPreviewSize = UIScreen.main.bounds.width * 0.5

    // MAM request page size
    static let mamRequestPageSize = 50

    static let messagesLimitSize = 20

    // Keychain entry name
    static let keychainName = "another.im-ios"

    // Chat list
    static let pinnedChatsLimit: Int = 3

    // Attachments
    static let overheadSizeBytes: Int = 16 // overhead size for encrypting
}

final actor FolderWrapper {
    static let shared = FolderWrapper()
    let fileFolder: URL
    private init() {
        // swiftlint:disable:next force_unwrapping
        let documentsURL = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
        let subdirectoryURL = documentsURL.appendingPathComponent("Downloads")
        if !FileManager.default.fileExists(atPath: subdirectoryURL.path) {
            try? FileManager.default.createDirectory(at: subdirectoryURL, withIntermediateDirectories: true, attributes: nil)
        }
        fileFolder = subdirectoryURL
    }
}

enum BuildGitInfo {
    static var branch: String {
        Bundle.main.object(forInfoDictionaryKey: "GIT_BRANCH") as? String ?? "unknown"
    }

    static var hash: String {
        Bundle.main.object(forInfoDictionaryKey: "GIT_HASH") as? String ?? "unknown"
    }

    static var displayString: String {
        "\(branch)@\(hash)"
    }
}
