import UIKit

extension UIApplication {
    /// A privacy pane of System Settings, for the Mac's `settingsURL`.
    enum PrivacyPane: String {
        case all = "Privacy"
        case camera = "Privacy_Camera"
        case photos = "Privacy_Photos"
    }

    /// The app's page in Settings on iPhone and iPad, where the camera,
    /// microphone, photos and local network allow the app or not. On the
    /// Mac `openSettingsURLString` opens the app's own settings window,
    /// which macOS builds from a Settings.bundle the app has none of, so
    /// nothing opens; there it is System Settings at Privacy & Security,
    /// at `pane` when one is asked for.
    static func settingsURL(pane: PrivacyPane = .all) -> URL? {
        #if targetEnvironment(macCatalyst)
        URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane.rawValue)")
        #else
        URL(string: openSettingsURLString)
        #endif
    }
}
