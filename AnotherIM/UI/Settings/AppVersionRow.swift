import SwiftfulRouting
import SwiftUI

/// The app's version under About: its line and libtacky's, centred and quiet; a tap copies them with the system
/// and the device, and a toast says so.
struct AppVersionRow: View {
    @Environment(\.router) private var router

    var body: some View {
        Button {
            let title = AppVersion.copyReport()
            router.showStatusToast(.normal(iconName: "document.on.document", title: title))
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
        .accessibilityHint(AppVersion.copyHint)
        .accessibilityIdentifier("settings.version")
    }
}
