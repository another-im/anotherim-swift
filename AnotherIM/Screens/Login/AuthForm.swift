import SwiftUI
import UIKit

/// The pieces the sign-in and sign-up screens are drawn with: one centred
/// column (400 pt at most, the web's welcome card is 420 px), the logo mark,
/// a title and a line under it, fields grouped on one soft fill with
/// hairlines between them, a full-width button that shows when it is busy,
/// an error in place, and quiet text buttons for the other ways in
/// (anotherim-js `welcome.ts` and `signin-card.ts`).
enum AuthForm {
    static let columnWidth: CGFloat = 400
    static let rowHeight: CGFloat = 50
    static let cornerRadius: CGFloat = 12
    /// A row's text after its symbol.
    static let textInset: CGFloat = 44

    /// The welcome screen's deep blue (welcome.ts `--welcome-start`/`--welcome-end`).
    static let brandStart = Color(red: 0x1B / 255, green: 0x66 / 255, blue: 0xA8 / 255)
    static let brandEnd = Color(red: 0x00 / 255, green: 0x29 / 255, blue: 0x4C / 255)
}

// MARK: - Layout
extension AuthForm {
    /// The page: the column centred in the space the keyboard leaves,
    /// scrolling when it does not fit.
    struct Page<Content: View>: View {
        @ViewBuilder var content: Content

        @Environment(\.horizontalSizeClass) private var sizeClass

        var body: some View {
            GeometryReader { proxy in
                ScrollView {
                    VStack(spacing: 0) {
                        content
                    }
                    .frame(maxWidth: AuthForm.columnWidth)
                    .padding(.horizontal, sizeClass == .compact ? 24 : 32)
                    .padding(.vertical, 32)
                    .frame(maxWidth: .infinity, minHeight: proxy.size.height)
                    .contentShape(Rectangle())
                    // A tap off the fields puts the keyboard away.
                    .onTapGesture {
                        UIApplication.shared.sendAction(
                            #selector(UIResponder.resignFirstResponder),
                            to: nil,
                            from: nil,
                            for: nil
                        )
                    }
                }
                .scrollDismissesKeyboard(.interactively)
                .scrollBounceBehavior(.basedOnSize)
            }
            .background(SharedStyle.Colors.Background.light.ignoresSafeArea())
        }
    }

    /// The mark, a title and one line under it.
    struct Header: View {
        let title: String
        let subtitle: String

        var body: some View {
            VStack(spacing: 0) {
                LogoMark()
                    .padding(.bottom, 24)

                Text(title)
                    .font(SharedStyle.Fonts.display)
                    .foregroundStyle(SharedStyle.Colors.Text.main)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)

                Text(subtitle)
                    .font(SharedStyle.Fonts.body2)
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
                    .multilineTextAlignment(.center)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 8)
            }
            .frame(maxWidth: .infinity)
            .padding(.bottom, 32)
        }
    }

    /// anotherim-logo.svg's silver figure on the welcome screen's blue.
    struct LogoMark: View {
        var size: CGFloat = 72

        var body: some View {
            RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [AuthForm.brandStart, AuthForm.brandEnd],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .overlay {
                    // The light from the top the web paints over its gradient.
                    RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
                        .fill(
                            RadialGradient(
                                colors: [Color.white.opacity(0.22), Color.white.opacity(0)],
                                center: .top,
                                startRadius: 0,
                                endRadius: size * 0.9
                            )
                        )
                }
                .overlay {
                    Image(.logoMark)
                        .resizable()
                        .scaledToFit()
                        .padding(size * 0.18)
                        .shadow(color: .black.opacity(0.18), radius: 1, y: 1)
                }
                .frame(width: size, height: size)
                .shadow(color: AuthForm.brandEnd.opacity(0.28), radius: 14, y: 6)
                .accessibilityHidden(true)
        }
    }
}

// MARK: - Fields
extension AuthForm {
    /// Rows on one rounded fill, a hairline between them.
    struct Group<Content: View>: View {
        @ViewBuilder var content: Content

        var body: some View {
            VStack(spacing: 0) {
                content
            }
            .background(
                SharedStyle.Colors.Background.dark,
                in: RoundedRectangle(cornerRadius: AuthForm.cornerRadius, style: .continuous)
            )
            .clipShape(RoundedRectangle(cornerRadius: AuthForm.cornerRadius, style: .continuous))
        }
    }

    /// The hairline between two rows, from under the symbol to the edge.
    struct Divider: View {
        @Environment(\.displayScale) private var displayScale

        var body: some View {
            Rectangle()
                .fill(SharedStyle.Colors.Shape.separator.opacity(0.35))
                .frame(height: 1 / displayScale)
                .padding(.leading, AuthForm.textInset)
        }
    }

    /// A row: a symbol, then whatever it holds.
    struct Row<Content: View>: View {
        let symbol: String
        @ViewBuilder var content: Content

        var body: some View {
            HStack(spacing: 0) {
                Image(systemName: symbol)
                    .font(SharedStyle.Fonts.body2)
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
                    .frame(width: AuthForm.textInset)
                    .accessibilityHidden(true)
                content
            }
            .frame(minHeight: AuthForm.rowHeight)
        }
    }

    /// A text field in a row: no capitals, no corrections, Return to go on.
    struct TextRow<Focus: Hashable>: View {
        let symbol: String
        let prompt: String
        @Binding var text: String
        var focus: FocusState<Focus?>.Binding
        let field: Focus
        var contentType: UITextContentType?
        var keyboardType: UIKeyboardType = .default
        var submitLabel: SubmitLabel = .next
        var isDisabled = false
        let onSubmit: () -> Void

        var body: some View {
            Row(symbol: symbol) {
                SwiftUI.TextField(
                    "",
                    text: $text,
                    prompt: Text(prompt).foregroundStyle(SharedStyle.Colors.Text.placeholder)
                )
                .font(SharedStyle.Fonts.body2)
                .foregroundStyle(SharedStyle.Colors.Text.main)
                .textContentType(contentType)
                .keyboardType(keyboardType)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled(true)
                .submitLabel(submitLabel)
                .focused(focus, equals: field)
                .onSubmit(onSubmit)
                .disabled(isDisabled)
                .padding(.trailing, 14)
                .accessibilityLabel(prompt)
            }
            .contentShape(Rectangle())
            .onTapGesture { focus.wrappedValue = field }
        }
    }

    /// A password in a row, with the eye to show it.
    struct PasswordRow<Focus: Hashable>: View {
        let prompt: String
        @Binding var text: String
        var focus: FocusState<Focus?>.Binding
        let field: Focus
        var isNewPassword = false
        var submitLabel: SubmitLabel = .go
        var isDisabled = false
        let onSubmit: () -> Void

        @State private var isRevealed = false

        var body: some View {
            Row(symbol: "lock") {
                SwiftUI.Group {
                    if isRevealed {
                        SwiftUI.TextField("", text: $text, prompt: promptText)
                    } else {
                        SwiftUI.SecureField("", text: $text, prompt: promptText)
                    }
                }
                .font(SharedStyle.Fonts.body2)
                .foregroundStyle(SharedStyle.Colors.Text.main)
                .textContentType(isNewPassword ? .newPassword : .password)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled(true)
                .privacySensitive(true)
                .submitLabel(submitLabel)
                .focused(focus, equals: field)
                .onSubmit(onSubmit)
                .disabled(isDisabled)
                .accessibilityLabel(prompt)

                Button {
                    let wasFocused = focus.wrappedValue == field
                    isRevealed.toggle()
                    if wasFocused {
                        focus.wrappedValue = field
                    }
                } label: {
                    Image(systemName: isRevealed ? "eye.slash" : "eye")
                        .font(SharedStyle.Fonts.body2)
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                        .frame(width: AuthForm.textInset, height: AuthForm.rowHeight)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(
                    isRevealed
                        ? String(localized: "Auth.password.hide", defaultValue: "Hide password")
                        : String(localized: "Auth.password.show", defaultValue: "Show password")
                )
            }
            .contentShape(Rectangle())
            .onTapGesture { focus.wrappedValue = field }
        }

        private var promptText: Text {
            Text(prompt).foregroundStyle(SharedStyle.Colors.Text.placeholder)
        }
    }

    /// A field's caption under its group: a hint, or what is wrong with it.
    struct Note: View {
        let text: String
        var isError = false

        var body: some View {
            Text(text)
                .font(SharedStyle.Fonts.body3)
                .foregroundStyle(isError ? SharedStyle.Colors.Status.red : SharedStyle.Colors.Text.sub)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 4)
        }
    }

    /// What went wrong, in place, above the button.
    struct ErrorBanner<Actions: View>: View {
        let message: String
        @ViewBuilder var actions: Actions

        var body: some View {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: "exclamationmark.circle.fill")
                    .font(SharedStyle.Fonts.body2)
                VStack(alignment: .leading, spacing: 6) {
                    Text(message)
                        .font(SharedStyle.Fonts.body2)
                        .fixedSize(horizontal: false, vertical: true)
                    actions
                }
                Spacer(minLength: 0)
            }
            .foregroundStyle(SharedStyle.Colors.Status.red)
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .background(
                SharedStyle.Colors.Status.red.opacity(0.1),
                in: RoundedRectangle(cornerRadius: AuthForm.cornerRadius, style: .continuous)
            )
            .accessibilityElement(children: .combine)
        }
    }
}

extension AuthForm.ErrorBanner where Actions == EmptyView {
    init(message: String) {
        self.init(message: message) { EmptyView() }
    }
}

// MARK: - Buttons
extension AuthForm {
    /// The one prominent button: full width, a spinner while it works.
    struct PrimaryButton: View {
        let title: String
        var busyTitle: String?
        var isBusy = false
        var isEnabled = true
        let action: () -> Void

        var body: some View {
            Button(action: action) {
                HStack(spacing: 10) {
                    if isBusy {
                        ProgressView()
                            .progressViewStyle(.circular)
                            .tint(SharedStyle.Colors.Text.primaryButton)
                    }
                    Text(isBusy ? busyTitle ?? title : title)
                }
                .font(SharedStyle.Fonts.head2semibold)
                .foregroundStyle(SharedStyle.Colors.Text.primaryButton)
                .frame(maxWidth: .infinity, minHeight: AuthForm.rowHeight)
                .background(
                    SharedStyle.Colors.Elements.active,
                    in: RoundedRectangle(cornerRadius: AuthForm.cornerRadius, style: .continuous)
                )
                .opacity(isEnabled || isBusy ? 1 : 0.55)
                .contentShape(RoundedRectangle(cornerRadius: AuthForm.cornerRadius, style: .continuous))
            }
            .buttonStyle(PressableButtonStyle())
            .disabled(!isEnabled || isBusy)
            .animation(.easeInOut(duration: 0.15), value: isBusy)
            .animation(.easeInOut(duration: 0.15), value: isEnabled)
        }
    }

    /// A quiet way elsewhere: accent text, no box.
    struct QuietButton: View {
        let title: String
        var symbol: String?
        let action: () -> Void

        var body: some View {
            Button(action: action) {
                HStack(spacing: 6) {
                    if let symbol {
                        Image(systemName: symbol)
                    }
                    Text(title)
                }
                .font(SharedStyle.Fonts.body2semibold)
                .foregroundStyle(SharedStyle.Colors.Elements.active)
                .padding(.vertical, 8)
                .padding(.horizontal, 4)
                .contentShape(Rectangle())
            }
            .buttonStyle(PressableButtonStyle())
        }
    }

    /// "Don't have an account? Create one": the words quiet, the link not.
    struct PromptLink: View {
        let prompt: String
        let link: String
        let action: () -> Void

        var body: some View {
            Button(action: action) {
                Text("\(Text(prompt).foregroundStyle(SharedStyle.Colors.Text.sub)) \(linkText)")
                    .font(SharedStyle.Fonts.body2)
                    .multilineTextAlignment(.center)
                    .padding(.vertical, 8)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressableButtonStyle())
        }

        private var linkText: Text {
            Text(link)
                .foregroundStyle(SharedStyle.Colors.Elements.active)
                .fontWeight(.semibold)
        }
    }

    /// The fold for what most people never need (a WebSocket URL).
    struct Disclosure: View {
        let title: String
        @Binding var isExpanded: Bool

        var body: some View {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    isExpanded.toggle()
                }
            } label: {
                HStack(spacing: 4) {
                    Text(title)
                    Image(systemName: "chevron.down")
                        .font(SharedStyle.Fonts.body4)
                        .rotationEffect(.degrees(isExpanded ? 180 : 0))
                }
                .font(SharedStyle.Fonts.body3)
                .foregroundStyle(SharedStyle.Colors.Text.sub)
                .padding(.vertical, 6)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }
}

// MARK: - Choices
extension AuthForm {
    /// A choice from a short list in a row: what is chosen, and the menu.
    struct MenuRow<Element: UniversalInputSelectionElement>: View {
        let symbol: String
        let prompt: String
        let elements: [Element]
        @Binding var selected: Element?
        var isDisabled = false

        var body: some View {
            Row(symbol: symbol) {
                Menu {
                    ForEach(elements) { element in
                        Button {
                            selected = element
                        } label: {
                            if element == selected {
                                Label(element.text ?? "", systemImage: "checkmark")
                            } else {
                                Text(element.text ?? "")
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 8) {
                        Text(selected?.text ?? prompt)
                            .font(SharedStyle.Fonts.body2)
                            .foregroundStyle(selected == nil ? SharedStyle.Colors.Text.placeholder : SharedStyle.Colors.Text.main)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.up.chevron.down")
                            .font(SharedStyle.Fonts.body4)
                            .foregroundStyle(SharedStyle.Colors.Text.sub)
                    }
                    .padding(.trailing, 16)
                    .frame(minHeight: AuthForm.rowHeight)
                    .contentShape(Rectangle())
                }
                .disabled(isDisabled)
                .accessibilityLabel(prompt)
            }
        }
    }

    /// A field's name over its group.
    struct FieldLabel: View {
        let text: String

        var body: some View {
            Text(text)
                .font(SharedStyle.Fonts.body3semibold)
                .foregroundStyle(SharedStyle.Colors.Text.sub)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 4)
        }
    }
}
