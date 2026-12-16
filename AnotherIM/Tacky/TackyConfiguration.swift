import Foundation
import UIKit

/// How the app starts the backend: the arguments every host passes
/// (TACKY-MIGRATION.md §3, Phase 0 step 7) and where the profile lives.
///
/// `-transient 0` is the one that matters: `taco_type`'s default is 1, and
/// then nothing is persisted. `-app-name another-im-ios` names the product
/// (ONE-CLIENT.md §0.8: every client keeps its profile under
/// `<base>/libtacky/<product>`); the three directories are still passed
/// explicitly so they land in the app's own Application Support, where the
/// files get the `completeUntilFirstUserAuthentication` protection the app
/// sets and stay out of backups -- and not in the app-group container,
/// whose locks iOS kills a suspending app for (`AppSharedPaths`, review
/// 2026-09-29, H1). What the Notification Service Extension reads (the mute
/// mirror, `AppSharedPaths.muteMirrorURL`) is still in the container.
///
/// `-media-backend host`: media belongs to WebRTC.xcframework in the app
/// (media_host.tcl); the archive is built without libdatachannel.
///
/// `-transfer builtin`: Tacky moves the bytes of every HTTP transfer itself,
/// over rustls with the account's certificate answers -- its own and the
/// app's (`http upload` / `http download` through `TackyTransfers`, the
/// broker's token through `http request`). It is the taco's default; named
/// so the app does not depend on that, since it has no HTTP client left.
enum TackyConfiguration {
    static let appName = "another-im-ios"
    /// The name the caps, the OMEMO device label and other clients show; the
    /// Mac Catalyst build says it is the Mac's. Only the name: `appName`,
    /// and with it the profile's directory, is the same on both.
    #if targetEnvironment(macCatalyst)
    static let clientName = "another.im (macOS)"
    #else
    static let clientName = "another.im (iOS)"
    #endif

    /// The XEP-0030 identity type the caps advertise: `pc` for the Mac
    /// Catalyst build, else `phone` or `tablet`.
    @MainActor
    static var clientForm: String {
        #if targetEnvironment(macCatalyst)
        "pc"
        #else
        UIDevice.current.userInterfaceIdiom == .pad ? "tablet" : "phone"
        #endif
    }

    struct Directories: Sendable {
        let config: URL
        let data: URL
        let cache: URL
    }

    /// `<the app's Application Support>/libtacky/another-im-ios/{config,data,cache}`.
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
            // WebRTCWrapper restarts ICE (restartIce on setLocalDescription).
            "-media-ice-restart", "1",
            "-media-renegotiate", "1",
            "-transfer", "builtin",
            "-client-name", clientName,
            "-client-form", clientForm
        ]
        args.append(contentsOf: extra)
        return args
    }
}
