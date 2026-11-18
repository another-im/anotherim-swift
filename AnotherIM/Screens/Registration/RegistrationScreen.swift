import SwiftfulRouting
import SwiftUI
import UIKit

/// *Create an account*, as anotherim-js's sign-in card has it
/// (`views/signin-card.ts`, `#register`): the provider and *Change* first,
/// and the provider asked at once what it needs; then its XEP-0004 form,
/// drawn field by field, a CAPTCHA picture above its field. The provider is
/// the sign-in's (`SignInModel`, its provider screen): a change there asks
/// the new one, as web drops the sign-up when its provider screen opens and
/// asks again on coming back. Back is the screen it was opened from: the
/// welcome's, or the sign-in menu's.
struct RegistrationScreen: View {
    @Environment(\.router) private var router
    @EnvironmentObject private var appEnv: AppEnvironment
    @StateObject private var viewModel: RegistrationViewModel
    /// The sign-in card's, for its provider: the menu's own when opened from
    /// it, else one of the welcome's, made once for this screen.
    @StateObject private var signIn: SignInModel
    private let onCompleted: ((BareJID) -> Void)?

    /// Focus is keyed by the field's var; the step-one fields have names of their own.
    private enum FixedField {
        static let confirmPassword = "#confirmPassword"
    }

    @FocusState private var focus: String?
    @State private var scrollTarget: String?

    init(viewModel: @autoclosure @escaping () -> RegistrationViewModel, signIn: @autoclosure @escaping () -> SignInModel, onCompleted: ((BareJID) -> Void)? = nil) {
        _viewModel = StateObject(wrappedValue: viewModel())
        _signIn = StateObject(wrappedValue: signIn())
        self.onCompleted = onCompleted
    }

    var body: some View {
        VStack {
            ScrollView {
                VStack(spacing: SharedStyle.Space.x16) {
                    VStack(alignment: .center, spacing: SharedStyle.Space.x24) {
                        providerRow
                        if viewModel.form == nil {
                            askingBlock
                        } else {
                            formSubtitleText
                            formBlock
                            submitButton
                        }
                        Spacer()
                    }
                    .padding(.top, SharedStyle.Space.x8)
                }
                .padding(.horizontal, SharedStyle.Space.x16)
                .scrollTargetLayout()
            }
            .scrollPosition(id: $scrollTarget)
            .scrollDismissesKeyboard(.interactively)
            .safeAreaInset(edge: .bottom) { Color.clear.frame(height: SharedStyle.Space.x16) }
            .onChange(of: focus) { _, field in
                guard let field else { return }
                var transaction = Transaction()
                transaction.disablesAnimations = true
                withTransaction(transaction) {
                    scrollTarget = field
                }
            }
        }
        .skeleton { viewModel.phase == .submitting }
        .signInScreenChrome(String(localized: "SignIn.register", defaultValue: "Create an account"), large: true, backHidden: viewModel.phase == .submitting)
        .background(
            SharedStyle.Colors.Background.light
                .ignoresSafeArea()
        )
        .contentShape(Rectangle())
        .onTapGesture {
            focus = nil
        }
        .onChange(of: viewModel.phase) { _, phase in
            handlePhase(phase)
        }
        .onAppear {
            // Asked by itself on opening, and on coming back from the
            // provider screen, which ended the session (`onDisappear`).
            ask()
        }
        .onDisappear {
            viewModel.cancel()
        }
    }

    /// Ask the sign-in's provider what it needs.
    private func ask() {
        guard viewModel.form == nil, viewModel.phase == .idle else { return }
        viewModel.ask(signIn.provider, endpoint: signIn.endpoint)
    }
}

// MARK: - Content
private extension RegistrationScreen {
    /// The provider, its mark and Change, as on the sign-in menu.
    var providerRow: some View {
        HStack(spacing: SharedStyle.Space.x12) {
            ProviderMark(server: signIn.provider)
            VStack(alignment: .leading, spacing: SharedStyle.Space.x2) {
                Text(signIn.provider)
                    .font(SharedStyle.Fonts.headline)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(String(localized: "SignIn.provider", defaultValue: "Provider"))
                    .font(SharedStyle.Fonts.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Button(String(localized: "SignIn.provider.change", defaultValue: "Change")) {
                focus = nil
                signIn.openingProvider()
                router.showScreen(.push) { _ in
                    SignInProviderScreen(model: signIn)
                }
            }
            .buttonStyle(.borderless)
            .disabled(viewModel.phase == .submitting)
        }
        .padding(SharedStyle.Space.x12)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))
        .accessibilityElement(children: .combine)
    }

    /// Before the form: what is being asked, and Try again once it failed.
    @ViewBuilder
    var askingBlock: some View {
        VStack(spacing: SharedStyle.Space.x16) {
            if viewModel.phase == .connecting {
                HStack(spacing: SharedStyle.Space.x12) {
                    ProgressView()
                    Text(String(localized: "SignIn.register.asking", defaultValue: "Asking \(viewModel.serverHost) what it needs…"))
                }
                .foregroundStyle(.secondary)
            } else {
                Text(String(localized: "SignIn.register.blurb", defaultValue: "Not every server hands out accounts; the default one does."))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Button {
                    viewModel.ask(signIn.provider, endpoint: signIn.endpoint)
                } label: {
                    Text(String(localized: "SignIn.register.tryAgain", defaultValue: "Try again"))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(!SignInMethods.validServer(signIn.provider))
            }
        }
        .font(SharedStyle.Fonts.subheadline)
        .frame(maxWidth: .infinity)
    }

    var formSubtitleText: some View {
        Text(formSubtitle)
            .font(SharedStyle.Fonts.callout)
            .foregroundStyle(SharedStyle.Colors.Text.sub)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// The server's own words above its form, or its name.
    var formSubtitle: String {
        let instructions = viewModel.form?.instructions.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !instructions.isEmpty { return instructions }
        let title = viewModel.form?.title.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !title.isEmpty { return title }
        return viewModel.serverHost
    }

    // MARK: Step two

    var formBlock: some View {
        LazyVStack(spacing: SharedStyle.Input.externalPadding) {
            ForEach(viewModel.visibleFields) { field in
                fieldView(field)
                    .id(field.variable)
                if field.variable == "password", field.isPassword {
                    confirmPasswordField
                }
            }
            if viewModel.canChooseChallenge {
                challengeSwitch
            }
        }
    }

    /// A server offering both a proof of work and a picture: this phone does
    /// the work unless the person would rather read the picture.
    var challengeSwitch: some View {
        Button {
            focus = nil
            viewModel.usePicture(!viewModel.usesPicture)
        } label: {
            Text(viewModel.usesPicture
                ? String(localized: "Registration.challenge.pow", defaultValue: "Skip the picture")
                : String(localized: "Registration.challenge.picture", defaultValue: "Solve a picture instead"))
                .font(SharedStyle.Fonts.callout)
                .foregroundStyle(SharedStyle.Colors.Elements.active)
        }
    }

    var submitButton: some View {
        Button {
            focus = nil
            viewModel.submit()
        } label: {
            Text(.registrationBtn)
        }
        .buttonStyle(PrimaryButtonStyle())
        .disabled(!viewModel.isInputValid || viewModel.isLoading)
        .padding(.top)
    }

    @ViewBuilder
    func fieldView(_ field: DataFormField) -> some View {
        let header = fieldHeader(field)
        let info = field.description.isEmpty ? nil : field.description
        switch field.type {
        case "fixed":
            Text(field.values.joined(separator: "\n"))
                .font(SharedStyle.Fonts.callout)
                .foregroundStyle(SharedStyle.Colors.Text.sub)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)

        case "boolean":
            SharedInputView(header: header, info: info) {
                Toggle(isOn: booleanBinding(field.variable)) {
                    Text(header)
                        .font(SharedStyle.Fonts.callout)
                        .foregroundStyle(SharedStyle.Colors.Text.main)
                }
                .tint(SharedStyle.Colors.Elements.active)
                .padding(.horizontal, SharedStyle.Input.padding)
            }

        case "list-single" where !field.options.isEmpty:
            SharedInputView(header: header, info: info) {
                UniversalInputCollection.DropDownMenu(
                    prompt: header,
                    elements: field.options.map(RegistrationOption.init),
                    selected: optionBinding(field),
                    focus: $focus,
                    fieldType: field.variable
                )
            }

        case "list-multi" where !field.options.isEmpty:
            SharedInputView(header: header, info: info) {
                VStack(spacing: SharedStyle.Space.x4) {
                    ForEach(field.options, id: \.value) { option in
                        Toggle(isOn: listValueBinding(option.value, variable: field.variable)) {
                            Text(option.label.isEmpty ? option.value : option.label)
                                .font(SharedStyle.Fonts.callout)
                                .foregroundStyle(SharedStyle.Colors.Text.main)
                        }
                        .tint(SharedStyle.Colors.Elements.active)
                    }
                }
                .padding(.horizontal, SharedStyle.Input.padding)
            }

        case "text-multi", "jid-multi":
            SharedInputView(header: header, info: info) {
                TextEditor(text: multiValueBinding(field.variable))
                    .focused($focus, equals: field.variable)
                    .font(SharedStyle.Fonts.callout)
                    .foregroundStyle(SharedStyle.Colors.Text.main)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .frame(minHeight: 96)
                    .padding(SharedStyle.Space.x4)
                    .background {
                        RoundedRectangle(cornerRadius: SharedStyle.CornerRadius.default)
                            .foregroundStyle(SharedStyle.Colors.Background.dark)
                    }
            }

        case "text-private":
            SharedInputView(header: header, info: info) {
                UniversalInputCollection.SecureField(
                    prompt: field.variable == "password" ? String(localized: .registrationPasswordHint) : header,
                    text: singleValueBinding(field.variable),
                    focus: $focus,
                    fieldType: field.variable,
                    submitLabel: .next,
                    isNewPassword: field.variable == "password",
                    action: {
                        focusNext(after: field.variable)
                    }
                )
            }

        default:
            SharedInputView(header: header, info: info) {
                if let image = viewModel.media[field.variable] {
                    CaptchaView(image: image, reload: viewModel.retry)
                }

                UniversalInputCollection.TextField(
                    prompt: fieldPrompt(field),
                    text: singleValueBinding(field.variable),
                    focus: $focus,
                    fieldType: field.variable,
                    contentType: contentType(for: field),
                    keyboardType: keyboardType(for: field),
                    submitLabel: isLast(field) ? .done : .next,
                    action: {
                        focusNext(after: field.variable)
                    }
                )
            }
        }
    }

    var confirmPasswordField: some View {
        SharedInputView(header: String(localized: .registrationConfirmPasswordLabel)) {
            UniversalInputCollection.SecureField(
                prompt: String(localized: .registrationConfirmPasswordHint),
                text: $viewModel.confirmPassword,
                focus: $focus,
                fieldType: FixedField.confirmPassword,
                submitLabel: .next,
                error: Binding(get: { viewModel.confirmPasswordError }, set: { _ in }),
                isNewPassword: true,
                action: {
                    focusNext(after: "password")
                }
            )
            .id(FixedField.confirmPassword)
        }
    }

    // MARK: Field helpers

    func fieldHeader(_ field: DataFormField) -> String {
        switch field.variable {
        case "username": return String(localized: .registrationUsernameLabel)
        case "password": return String(localized: .registrationPasswordLabel)

        default:
            if field.variable == viewModel.captchaVariable { return String(localized: .registrationCaptchaLabel) }
            return field.label.isEmpty ? field.variable : field.label
        }
    }

    func fieldPrompt(_ field: DataFormField) -> String {
        switch field.variable {
        case "username": return String(localized: .registrationUsernameHint)

        default:
            if field.variable == viewModel.captchaVariable { return String(localized: .registrationCaptchaHint) }
            return field.label.isEmpty ? field.variable : field.label
        }
    }

    func contentType(for field: DataFormField) -> UITextContentType {
        let name = field.variable.lowercased()
        if field.variable == viewModel.captchaVariable { return .oneTimeCode }
        if name == "username" { return .username }
        if name == "email" || field.type == "jid-single" { return .emailAddress }
        if name == "name" || name == "fullname" || name == "first" || name == "last" { return .name }
        return .nickname
    }

    func keyboardType(for field: DataFormField) -> UIKeyboardType {
        let name = field.variable.lowercased()
        if name == "email" || field.type == "jid-single" { return .emailAddress }
        if name == "url" { return .URL }
        return .default
    }

    /// The vars the keyboard's Next walks through, the confirmation after the password.
    var focusOrder: [String] {
        var order: [String] = []
        for field in viewModel.visibleFields where field.type != "fixed" && field.type != "boolean" {
            order.append(field.variable)
            if field.variable == "password", field.isPassword {
                order.append(FixedField.confirmPassword)
            }
        }
        return order
    }

    func isLast(_ field: DataFormField) -> Bool {
        focusOrder.last == field.variable
    }

    func focusNext(after variable: String) {
        let order = focusOrder
        guard let index = order.firstIndex(of: variable), index + 1 < order.count else {
            focus = nil
            return
        }
        focus = order[index + 1]
    }

    func singleValueBinding(_ variable: String) -> Binding<String> {
        Binding(
            get: { viewModel.values[variable]?.first ?? "" },
            set: { viewModel.values[variable] = [$0] }
        )
    }

    func multiValueBinding(_ variable: String) -> Binding<String> {
        Binding(
            get: { (viewModel.values[variable] ?? []).joined(separator: "\n") },
            set: {
                viewModel.values[variable] = $0
                    .split(separator: "\n", omittingEmptySubsequences: false)
                    .map(String.init)
            }
        )
    }

    func booleanBinding(_ variable: String) -> Binding<Bool> {
        Binding(
            get: {
                guard let value = viewModel.values[variable]?.first?.lowercased() else { return false }
                return value == "1" || value == "true"
            },
            set: { viewModel.values[variable] = [$0 ? "1" : "0"] }
        )
    }

    func optionBinding(_ field: DataFormField) -> Binding<RegistrationOption?> {
        Binding(
            get: {
                guard let current = viewModel.values[field.variable]?.first,
                      let option = field.options.first(where: { $0.value == current })
                else { return nil }
                return RegistrationOption(option)
            },
            set: { viewModel.values[field.variable] = $0.map { [$0.id] } ?? [] }
        )
    }

    func listValueBinding(_ value: String, variable: String) -> Binding<Bool> {
        Binding(
            get: { viewModel.values[variable, default: []].contains(value) },
            set: { selected in
                var current = viewModel.values[variable, default: []]
                if selected {
                    if !current.contains(value) {
                        current.append(value)
                    }
                } else {
                    current.removeAll { $0 == value }
                }
                viewModel.values[variable] = current
            }
        )
    }
}

// MARK: - Phase handling
private extension RegistrationScreen {
    func handlePhase(_ phase: RegistrationPhase) {
        switch phase {
        case .ready:
            // A fresh form after a retry: the answers are back, only the CAPTCHA is blank.
            if let captcha = viewModel.captchaVariable, viewModel.value(for: captcha).isEmpty, !viewModel.value(for: "username").isEmpty {
                focus = captcha
            } else {
                focus = viewModel.visibleFields.first { $0.type != "fixed" && $0.type != "boolean" }?.variable
            }

        case .error(let message):
            let canRetry = viewModel.form != nil
            router.showAlert(
                .alert,
                title: String(localized: .globalError),
                subtitle: message
            ) {
                if canRetry {
                    Button(.globalRetry) {
                        viewModel.retry()
                    }
                }
                Button(.globalOk, role: .cancel) {
                    viewModel.dismissError()
                }
            }

        case .completed(let bareJID):
            onCompleted?(bareJID)

        case .idle, .connecting, .submitting:
            break
        }
    }
}

// MARK: - Captcha
private struct CaptchaView: View {
    let image: UIImage
    let reload: () -> Void

    var body: some View {
        HStack(spacing: SharedStyle.Space.x12) {
            Image(uiImage: image)
                .resizable()
                .scaledToFit()
                .frame(height: 80)

            Spacer()

            Button(action: reload) {
                HStack(spacing: SharedStyle.Space.x12) {
                    Image(systemName: "arrow.circlepath")
                        .frame(width: 44, height: 44)

                    Text(.registrationCaptchaRefresh)
                        .font(SharedStyle.Fonts.callout)
                }
                .foregroundStyle(SharedStyle.Colors.Elements.active)
            }
        }
    }
}
