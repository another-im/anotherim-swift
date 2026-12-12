import SwiftfulRouting
import SwiftUI
import UIKit

/// The app's version under About: its line and libtacky's, centred and quiet; a tap copies them with the system
/// and the device, and a toast says so.
struct AppVersionRow: View {
    @Environment(\.router) private var router

    var body: some View {
        Button {
            UIPasteboard.general.string = AppVersion.report
            router.showStatusToast(.normal(
                iconName: "document.on.document",
                title: String(localized: "Settings.about.versionCopied", defaultValue: "Copied")
            ))
        } label: {
            VStack(spacing: SharedStyle.Space.x2) {
                Text(verbatim: AppVersion.version)
                Text(verbatim: AppVersion.tacky)
            }
            .font(SharedStyle.Fonts.footnote)
            .foregroundStyle(SharedStyle.Colors.Text.sub)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity, minHeight: SharedStyle.Size.hitTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint(String(localized: "Settings.about.versionCopyHint", defaultValue: "Copies the version"))
        .accessibilityIdentifier("settings.version")
    }
}
