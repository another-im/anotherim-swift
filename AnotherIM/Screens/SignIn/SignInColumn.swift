import SwiftfulRouting
import SwiftUI

/// The sign-in in a wide window (the Mac, an iPad), as anotherim-js's
/// desktop window draws it (`views/welcome.ts`, `.safe`): one column about
/// a phone's width in the middle of the window, not the whole window's
/// width; and on the Mac with the Mac's own controls and no bar: Back (or
/// Cancel) is a button in the window's top corner, as macOS Telegram's
/// sign-in has it, Esc its key. The phone keeps its form and its bar.
enum SignInColumn {
    /// The column's width, web's `width: min(420px, 100%)` less its gutters.
    static let width: CGFloat = 380

    /// A wide window: the Mac's, or an iPad's at full width.
    static func isWide(_ sizeClass: UserInterfaceSizeClass?) -> Bool {
        SharedStyle.isMac || sizeClass == .regular
    }
}

/// Back (or Cancel) in the window's top corner, for a wide window's
/// screen, which has no bar: Esc goes back too.
struct SignInBackButton: View {
    enum Kind {
        case back
        case cancel
    }

    let kind: Kind
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            switch kind {
            case .back:
                Label(String(localized: "SignIn.back", defaultValue: "Back"), systemImage: "chevron.backward")

            case .cancel:
                Text(.globalCancel)
            }
        }
        .buttonStyle(.borderless)
        .keyboardShortcut(.cancelAction)
        .accessibilityIdentifier("signIn.back")
    }
}

/// A sign-in screen drawn as a form (the provider, the QR code, the
/// organisation, the restore, the sign-up): on a phone its bar, as before;
/// in a wide window the form in the column, Back over its title.
struct SignInScreenChrome: ViewModifier {
    @Environment(\.router) private var router
    @Environment(\.horizontalSizeClass) private var sizeClass

    let title: String
    let large: Bool
    let backHidden: Bool

    func body(content: Content) -> some View {
        if SignInColumn.isWide(sizeClass) {
            content
                .frame(maxWidth: SignInColumn.width + 40)
                .frame(maxWidth: .infinity)
                .safeAreaInset(edge: .top, spacing: 0) {
                    VStack(spacing: SharedStyle.Space.x8) {
                        HStack {
                            SignInBackButton(kind: .back) {
                                router.dismissScreen()
                            }
                            .opacity(backHidden ? 0 : 1)
                            .disabled(backHidden)
                            Spacer()
                        }
                        Text(title)
                            .font(SharedStyle.Fonts.title2.bold())
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: SignInColumn.width)
                            .accessibilityAddTraits(.isHeader)
                    }
                    .padding(.horizontal, SharedStyle.Space.x16)
                    .padding(.top, SharedStyle.Space.x8)
                }
                .background(Color(.systemGroupedBackground).ignoresSafeArea())
                .toolbar(.hidden, for: .navigationBar)
        } else {
            content
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(large ? .large : .inline)
                .toolbar(.visible, for: .navigationBar)
                .navigationBarBackButtonHidden(backHidden)
        }
    }
}

extension View {
    /// The sign-in screen's bar on a phone, the column in a wide window.
    func signInScreenChrome(_ title: String, large: Bool = false, backHidden: Bool) -> some View {
        modifier(SignInScreenChrome(title: title, large: large, backHidden: backHidden))
    }
}

/// A field of the wide column: the Mac's rounded-rect text field, or, on an
/// iPad, a filled box a finger's height; `suffix` (the provider after the
/// username) inside the box, at its end, as web's `.with-suffix` has it.
struct SignInField<Field: View>: View {
    var suffix: String?
    @ViewBuilder let field: Field

    var body: some View {
        HStack(spacing: 0) {
            field
                .textFieldStyle(.plain)
            if let suffix {
                Text(verbatim: suffix)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, SharedStyle.Space.x12)
        .frame(minHeight: SharedStyle.isMac ? 36 : 44)
        .background(
            RoundedRectangle(cornerRadius: SharedStyle.isMac ? 6 : 10, style: .continuous)
                .fill(Color(.tertiarySystemFill))
        )
        .overlay(
            RoundedRectangle(cornerRadius: SharedStyle.isMac ? 6 : 10, style: .continuous)
                .strokeBorder(Color(.separator), lineWidth: 0.5)
        )
    }
}
