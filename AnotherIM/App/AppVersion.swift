import Foundation

enum AppVersion {
    static var version: String {
        let info = Bundle.main.infoDictionary
        let appVersion = info?["CFBundleShortVersionString"] as? String ?? "Unknown"
        let appBuild = info?[kCFBundleVersionKey as String] as? String ?? "Unknown"
        let gitInfo = BuildGitInfo.displayString
        return "v \(appVersion) build \(appBuild) (\(gitInfo))"
    }

    /// The libtacky the backend is built from, as the build stamped it (`git describe` of the tacky submodule).
    static var tacky: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "TACKY_VERSION") as? String ?? "unknown"
        return "libtacky \(version)"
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
        "https://another.im/source.html"
    }

    static var supportContactUrl: String {
        "https://another.im/contact.html"
    }

    static var appstoreId: String {
        "6737611571"
    }

    static var appstoreReviewUrlString: String {
        "https://apps.apple.com/app/id\(appstoreId)?action=write-review"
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
