import SwiftfulRouting
import SwiftUI

/// The sign-in's screens on the kit: the own bar with Back (or Cancel) and the title, the form under it, and in a
/// wide window (the Mac, an iPad at full width) the form in one column about a phone's width in the middle, as
/// anotherim-js's desktop window draws its card (`views/welcome.ts`, `.safe`). Esc goes back in either.
enum SignInColumn {
    /// web's `width: min(420px, 100%)`
    static let width: CGFloat = 420

    static func isWide(_ sizeClass: UserInterfaceSizeClass?) -> Bool {
        SharedStyle.isMac || sizeClass == .regular
    }
}

/// What the bar's leading control does: back to the screen under, or Cancel, which stops what the screen started.
enum SignInLeading {
    case back
    case cancel(() -> Void)
    case none
}

private struct SignInChrome: ViewModifier {
    @Environment(\.router) private var router
    @Environment(\.horizontalSizeClass) private var sizeClass

    let title: String
    let leading: SignInLeading

    func body(content: Content) -> some View {
        content
            .scrollContentBackground(.hidden)
            .frame(maxWidth: SignInColumn.isWide(sizeClass) ? SignInColumn.width : .infinity)
            .frame(maxWidth: .infinity)
            .background(Color(.systemGroupedBackground).ignoresSafeArea())
            .scrollDismissesKeyboard(.interactively)
            .kitBar(
                background: .color(Color(.systemGroupedBackground)),
                showsSeparator: false,
                leading: { leadingControl },
                title: { KitBarTitle(title: title) }
            )
            .navigationBarBackButtonHidden()
    }

    @ViewBuilder
    private var leadingControl: some View {
        switch leading {
        case .back:
            KitBackButton { router.dismissScreen() }
                .keyboardShortcut(.cancelAction)

        case .cancel(let action):
            KitBarTextButton(title: String(localized: .globalCancel), action: action)
                .keyboardShortcut(.cancelAction)
                .accessibilityIdentifier("signIn.back")

        case .none:
            EmptyView()
        }
    }
}

extension View {
    /// A sign-in screen's bar and column; `backHidden` while a step is under way, which is not left behind.
    func signInScreenChrome(_ title: String, backHidden: Bool) -> some View {
        modifier(SignInChrome(title: title, leading: backHidden ? .none : .back))
    }

    func signInScreenChrome(_ title: String, leading: SignInLeading) -> some View {
        modifier(SignInChrome(title: title, leading: leading))
    }

    /// A form's row that holds a wide button: no card under it, the button its whole width.
    func signInButtonRow() -> some View {
        listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
    }
}

/// The provider's mark: our logo for another.im, the first letter on its colour for any other (web's `#mark`).
struct ProviderMark: View {
    let server: String

    var body: some View {
        let side = SharedStyle.Fonts.element(SharedListRowIconSize.medium.size)
        Group {
            if server == SignInMethods.defaultServer {
                Image(.logo)
                    .resizable()
                    .scaledToFit()
            } else {
                let style = SharedStyle.Avatar.style(for: server)
                Text(verbatim: String(server.first ?? "?").uppercased())
                    .font(SharedStyle.Fonts.headline)
                    .foregroundStyle(server.isEmpty ? SharedStyle.Colors.Text.sub : style.ink)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Circle().fill(server.isEmpty ? Color(.tertiarySystemFill) : style.fill))
            }
        }
        .frame(width: side, height: side)
        .accessibilityHidden(true)
    }
}

/// The provider and Change: the first row of the sign-in and the sign-up.
struct SignInProviderRow: View {
    let provider: String
    var isEnabled = true
    let onChange: () -> Void

    var body: some View {
        // at the largest text sizes Change goes under the name, where a row would break the words
        ViewThatFits(in: .horizontal) {
            HStack(spacing: SharedStyle.Space.x12) {
                mark
                change
            }
            VStack(alignment: .leading, spacing: SharedStyle.Space.x8) {
                mark
                change
            }
        }
        .padding(.vertical, SharedStyle.Space.x2)
    }

    private var mark: some View {
        HStack(spacing: SharedStyle.Space.x12) {
            ProviderMark(server: provider)
            VStack(alignment: .leading, spacing: SharedStyle.Space.x2) {
                Text(provider)
                    .font(SharedStyle.Fonts.headline)
                    .foregroundStyle(SharedStyle.Colors.Text.main)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(String(localized: "SignIn.provider", defaultValue: "Provider"))
                    .font(SharedStyle.Fonts.caption)
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
        }
    }

    private var change: some View {
        Button(String(localized: "SignIn.provider.change", defaultValue: "Change"), action: onChange)
            .buttonStyle(.borderless)
            .tint(SharedStyle.Colors.Elements.active)
            .disabled(!isEnabled)
    }
}

/// A wide button's words with a spinner before them while it works.
struct SignInButtonLabel: View {
    let title: String
    var systemImage: String?
    var isWorking = false

    var body: some View {
        HStack(spacing: SharedStyle.Space.x8) {
            if isWorking {
                ProgressView()
                    .tint(.white)
            } else if let systemImage {
                Image(systemName: systemImage)
                    .accessibilityHidden(true)
            }
            Text(title)
        }
    }
}

/// A red line with its sign: what went wrong, said in the form.
struct SignInProblem: View {
    let text: String

    var body: some View {
        Label(text, systemImage: "exclamationmark.triangle.fill")
            .font(SharedStyle.Fonts.subheadline)
            .foregroundStyle(SharedStyle.Colors.Status.red)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isStaticText)
    }
}
