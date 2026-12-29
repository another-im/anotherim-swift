import SwiftfulRouting
import SwiftUI

/// Settings, About, Licenses: the app's licence, libtacky's and the third-party code's, each opening its text, and
/// where the source code of both is.
struct LicensesScreen: View {
    @Environment(\.router) private var router
    @Environment(\.openURL) private var openURL

    var body: some View {
        KitForm {
            Section {
                row(title: "another.im", subtitle: "Mozilla Public License 2.0", .app)
                row(title: "libtacky", subtitle: "GNU General Public License 3.0", .libtacky)
                row(title: String(localized: "Settings.licenses.components", defaultValue: "Open source components"), .thirdParty)
            }
            KitSection(
                title: String(localized: "Settings.licenses.source", defaultValue: "Source code"),
                note: String(
                    localized: "Settings.licenses.sourceNote",
                    defaultValue: "another.im includes libtacky, so the whole app is under the GPL 3.0. Anyone can get the source code of both here, free of charge"
                )
            ) {
                source(of: "another.im", at: AppVersion.sourceUrlString)
                source(of: "libtacky", at: AppVersion.tackySourceUrlString)
            }
        }
        .settingsPage(SettingsPage.licenses.title)
    }

    private func row(title: String, subtitle: String? = nil, _ text: LicenseText) -> some View {
        SettingsLinkRow(icon: .licenses, title: title, subtitle: subtitle) {
            router.showScreen(.push) { _ in LicenseTextScreen(title: title, text: text) }
        }
    }

    private func source(of name: String, at address: String) -> some View {
        SettingsOutsideRow(icon: .openSource, title: name) {
            guard let url = URL(string: address) else { return }
            openURL(url)
        }
    }
}

/// The licence texts in the bundle: the repository's own two files, and `make licences`'s.
enum LicenseText: CaseIterable {
    case app, libtacky, thirdParty

    var url: URL? {
        switch self {
        case .app: Bundle.main.url(forResource: "LICENSE", withExtension: nil)
        case .libtacky: Bundle.main.url(forResource: "COPYING", withExtension: nil)
        case .thirdParty: Bundle.main.url(forResource: "third-party", withExtension: "txt")
        }
    }

    @concurrent
    func read() async -> String? {
        url.flatMap { try? String(contentsOf: $0, encoding: .utf8) }
    }
}

struct LicenseTextScreen: View {
    let title: String
    let text: LicenseText
    @Environment(\.isInSettingsPane) private var isInSettingsPane
    @State private var words: String?

    var body: some View {
        LongTextView(text: words ?? "", font: SharedStyle.Fonts.longTextUIFont(inPane: isInSettingsPane))
            .ignoresSafeArea(edges: .bottom)
            .settingsPage(title)
            .task { words = await text.read() }
    }
}

/// A text of thousands of lines, read only: TextKit 2 lays out what is on screen, where a `Text` lays out all of it.
private struct LongTextView: UIViewRepresentable {
    let text: String
    let font: UIFont

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView(usingTextLayoutManager: true)
        view.isEditable = false
        view.backgroundColor = .clear
        view.textColor = UIColor(SharedStyle.Colors.Text.main)
        view.textContainerInset = UIEdgeInsets(
            top: SharedStyle.Space.x16, left: SharedStyle.Space.x8, bottom: SharedStyle.Space.x16, right: SharedStyle.Space.x8
        )
        view.textContainer.lineFragmentPadding = 0
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        if view.font != font { view.font = font }
        if view.text != text { view.text = text }
    }
}
