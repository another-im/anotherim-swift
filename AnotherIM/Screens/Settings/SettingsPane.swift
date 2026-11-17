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

extension View {
    /// A settings row whose section is open in the pane: the whole row
    /// marked, edge to edge, and said to be selected.
    func paneRow(_ isOpen: Bool) -> some View {
        listRowBackground(isOpen ? SharedStyle.Colors.Elements.active.opacity(0.12) : nil)
            .accessibilityAddTraits(isOpen ? .isSelected : [])
    }
}

extension EnvironmentValues {
    @Entry var settingsPane: SettingsPane?
    @Entry var isSettingsPaneRoot = false
}
