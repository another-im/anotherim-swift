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

    /// what a tap on the version copies: its two lines, then the system and the device
    static var report: String {
        "\(version)\n\(tacky)\n\(system)"
    }

    /// Copy the report to the general pasteboard, as anotherim-js copies; the words a toast says after it.
    @MainActor
    static func copyReport() -> String {
        UIPasteboard.general.string = report
        return String(localized: "Settings.about.versionCopied", defaultValue: "Copied")
    }

    static var copyHint: String {
        String(localized: "Settings.about.versionCopyHint", defaultValue: "Copies the version")
    }

    private static var system: String {
        if ProcessInfo.processInfo.isMacCatalystApp {
            let os = ProcessInfo.processInfo.operatingSystemVersion
            return "macOS \(os.majorVersion).\(os.minorVersion).\(os.patchVersion), \(sysctl("hw.model"))"
        }
        var name = utsname()
        uname(&name)
        let machine = withUnsafeBytes(of: &name.machine) { String(bytes: $0.prefix { $0 != 0 }, encoding: .utf8) } ?? "unknown"
        return "\(UIDevice.current.systemName) \(UIDevice.current.systemVersion), \(machine)"
    }

    private static func sysctl(_ key: String) -> String {
        var size = 0
        sysctlbyname(key, nil, &size, nil, 0)
        guard size > 0 else { return "unknown" }
        var bytes = [CChar](repeating: 0, count: size)
        sysctlbyname(key, &bytes, &size, nil, 0)
        return String(bytes: bytes.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, encoding: .utf8) ?? "unknown"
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

    static var sourceUrlString: String {
        "\(openSourceUrlString)/anotherim-swift"
    }

    static var tackySourceUrlString: String {
        "\(openSourceUrlString)/libtacky"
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
