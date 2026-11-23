import UIKit

enum AppVersion {
    static var version: String {
        let info = Bundle.main.infoDictionary
        let appVersion = info?["CFBundleShortVersionString"] as? String ?? "Unknown"
        let appBuild = info?[kCFBundleVersionKey as String] as? String ?? "Unknown"
        let gitInfo = BuildGitInfo.displayString
        return "v \(appVersion) build \(appBuild) (\(gitInfo))"
    }

    /// The libtacky the backend is built from, as the build stamped it and
    /// every host words it: "libtacky version: <LibraryVersion> (<hash>)".
    static var tacky: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "TACKY_VERSION") as? String ?? "unknown"
        return "libtacky version: \(version)"
    }

    static var name: String {
        Bundle.main.bundleIdentifier ?? "another.im"
    }

    // about.html and source.html were never published (404):
    // the site's front page and the forge stand in. The privacy policy is
    // PRIVACY.md in this repository, the address App Store Connect names too.
    static var applicationUrlString: String {
        "https://another.im"
    }

    static var privacyPolicyUrlString: String {
        "https://dev.another.im/another-im/anotherim-swift/src/branch/master/PRIVACY.md"
    }

    static var openSourceUrlString: String {
        "https://dev.another.im/another-im"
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
