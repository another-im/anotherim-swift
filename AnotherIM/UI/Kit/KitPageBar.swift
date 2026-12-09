import SwiftfulRouting
import SwiftUI

extension View {
    /// The bar of a page that opens in the app's modal, in the wide window's info panel or pushed: the cross at
    /// the leading edge at a modal's or the panel's root, Back on a pushed page (style guide 4в12).
    func kitPageBar<Trailing: View>(
        _ title: String,
        subtitle: String? = nil,
        @ViewBuilder trailing: @escaping () -> Trailing = { EmptyView() }
    ) -> some View {
        kitBar(title, subtitle: subtitle, leading: { KitPageLeadingButton() }, trailing: trailing)
    }
}

/// The way out of a page: the cross that closes its modal or the info panel at their roots, else Back.
struct KitPageLeadingButton: View {
    @Environment(\.router) private var router
    @Environment(\.sharedModal) private var modal
    @Environment(\.isModalRoot) private var isModalRoot
    @Environment(\.isInfoPanelRoot) private var isInfoPanelRoot
    @Environment(\.isSettingsPaneRoot) private var isSettingsPaneRoot
    @Environment(\.chatPane) private var chatPane

    var body: some View {
        if let modal, isModalRoot {
            KitCloseButton { modal.close(from: router) }
                .keyboardShortcut(.cancelAction)
        } else if isInfoPanelRoot {
            KitCloseButton { chatPane?.closeInfo() }
        } else if !isSettingsPaneRoot {
            KitBackButton { router.dismissScreen() }
                .keyboardShortcut(modal != nil ? .cancelAction : nil)
        }
    }
}
