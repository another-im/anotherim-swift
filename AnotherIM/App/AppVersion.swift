import UIKit

enum AppVersion {
    static var version: String {
        let info = Bundle.main.infoDictionary
        let appVersion = info?["CFBundleShortVersionString"] as? String ?? "Unknown"
        let appBuild = info?[kCFBundleVersionKey as String] as? String ?? "Unknown"
        let gitInfo = BuildGitInfo.displayString
        return "v \(appVersion) build \(appBuild) (\(gitInfo))"
    }

    static var name: String {
        Bundle.main.bundleIdentifier ?? "another.im"
    }

    static var applicationUrlString: String {
        "https://another.im/about.html"
    }

    static var privacyPolicyUrlString: String {
        "https://another.im/privacy.html"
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
}

private enum BuildGitInfo {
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
