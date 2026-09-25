import Foundation
import UIKit

/// How the app starts the backend: the arguments every host passes
/// (TACKY-MIGRATION.md §3, Phase 0 step 7) and where the profile lives.
///
/// `-transient 0` is the one that matters: `taco_type`'s default is 1, and
/// then nothing is persisted. `-app-name another-im-ios` names the product
/// (ONE-CLIENT.md §0.8: every client keeps its profile under
/// `<base>/tacky/<product>`); the three directories are still passed
/// explicitly so they land in the app-group container, where the files get
/// the `completeUntilFirstUserAuthentication` protection the app sets, and
/// where the Notification Service Extension can read what the app leaves
/// for it (the mute mirror, `AppSharedPaths.muteMirrorURL`).
///
/// `-media-backend host`: media belongs to WebRTC.xcframework in the app
/// (media_host.tcl); the archive is built without libdatachannel.
enum TackyConfiguration {
    static let appName = "another-im-ios"
    static let clientName = "another.im (iOS)"

    /// The XEP-0030 identity type the caps advertise: `phone` or `tablet`.
    @MainActor
    static var clientForm: String {
        UIDevice.current.userInterfaceIdiom == .pad ? "tablet" : "phone"
    }

    struct Directories: Sendable {
        let config: URL
        let data: URL
        let cache: URL
    }

    /// `<app group container>/tacky/another-im-ios/{config,data,cache}`.
    static func directories() throws -> Directories {
        let base = try AppSharedPaths.tackyRootURL()
        let dirs = Directories(
            config: base.appendingPathComponent("config", isDirectory: true),
            data: base.appendingPathComponent("data", isDirectory: true),
            cache: base.appendingPathComponent("cache", isDirectory: true)
        )
        for url in [dirs.config, dirs.data, dirs.cache] {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            try? FileManager.default.setAttributes(
                [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
                ofItemAtPath: url.path
            )
        }
        return dirs
    }

    /// The argument list for `tacky_create`.
    static func arguments(directories: Directories, clientForm: String, extra: [String] = []) -> [String] {
        var args = [
            "-transient", "0",
            "-app-name", appName,
            "-config-dir", directories.config.path,
            "-data-dir", directories.data.path,
            "-cache-dir", directories.cache.path,
            "-media-backend", "host",
            "-client-name", clientName,
            "-client-form", clientForm
        ]
        args.append(contentsOf: extra)
        return args
    }
}
