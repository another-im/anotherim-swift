import SwiftfulRouting
import SwiftUI

enum SettingsPage: Hashable {
    case account(BareJID)
    case privacy
    case security
    case interface
    case attachments
    case debug
}

@MainActor
@Observable
final class SettingsPane {
    private(set) var page: SettingsPage?
    private(set) var content: () -> AnyView = { AnyView(EmptyView()) }

    func show(_ page: SettingsPage, @ViewBuilder _ content: @escaping () -> some View) {
        self.content = { AnyView(content()) }
        self.page = page
    }

    func close() {
        page = nil
    }
}

struct SettingsPaneView: View {
    let pane: SettingsPane

    var body: some View {
        RouterView { _ in
            pane.content()
                .environment(\.isSettingsPaneRoot, true)
        }
        .id(pane.page)
    }
}

extension EnvironmentValues {
    @Entry var settingsPane: SettingsPane?
    @Entry var isSettingsPaneRoot = false
}
