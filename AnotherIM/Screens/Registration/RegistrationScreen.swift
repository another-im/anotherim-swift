import SwiftfulRouting
import SwiftUI
import UIKit

/// Sign-up in two steps: choose a server, then answer its form (porting
/// guide A4). The form is the server's XEP-0004 data form, drawn field by
/// field; a CAPTCHA picture sits above its field. Drawn as the sign-in is
/// (AuthForm).
struct RegistrationScreen: View {
    @Environment(\.router) private var router
    @EnvironmentObject private var appEnv: AppEnvironment
    @StateObject private var viewModel: RegistrationViewModel
    private let onCompleted: ((BareJID) -> Void)?

    /// Focus is keyed by the field's var; the step-one fields have names of their own.
    private enum FixedField {
        static let server = "#server"
        static let customServer = "#customServer"
        static let websocketURL = "#websocketURL"
        static let confirmPassword = "#confirmPassword"
    }

    @FocusState private var focus: String?

    init(viewModel: RegistrationViewModel, onCompleted: ((BareJID) -> Void)? = nil) {
        _viewModel = StateObject(wrappedValue: viewModel)
        self.onCompleted = onCompleted
    }

    var body: some View {
        AuthForm.Page {
            AuthForm.Header(
                title: String(localized: .registrationTitle),
                subtitle: viewModel.form == nil ? String(localized: .registrationSubtitle) : formSubtitle
            )

            if viewModel.form == nil {
                serverBlock
            } else {
                formBlock
            }

            if let error = errorMessage {
                AuthForm.ErrorBanner(message: error) {
                    if viewModel.form != nil {
                        Button(String(localized: .globalRetry)) {
                            viewModel.retry()
                        }
                        .font(SharedStyle.Fonts.body2semibold)
                        .buttonStyle(.plain)
                    }
                }
                .padding(.top, 16)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }

            if viewModel.form == nil {
                AuthForm.PrimaryButton(
                    title: String(localized: .loginBtn),
                    isBusy: viewModel.phase == .connecting,
                    isEnabled: viewModel.canConnect,
                    action: connect
                )
                .padding(.top, 20)

                AuthForm.PromptLink(
                    prompt: String(localized: .registrationAlreadyHaveAccount),
                    link: String(localized: .registrationSignIn),
                    action: openLogin
                )
                .padding(.top, 20)
            } else {
                AuthForm.PrimaryButton(
                    title: String(localized: .registrationBtn),
                    isBusy: viewModel.phase == .submitting,
                    isEnabled: viewModel.isInputValid,
                    action: submit
                )
                .padding(.top, 20)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: errorMessage)
        .navigationBarBackButtonHidden()
        .sharedTopBar(
            title: nil,
            subtitle: nil,
            background: .clear,
            leading: {
                SharedTopBarButton(
                    image: Image(systemName: "chevron.left"),
                    action: {
                        if viewModel.form != nil {
                            // Back to the server choice; the session goes with it.
                            viewModel.cancel()
                        } else {
                            router.dismissScreen()
                        }
                    }
                )
            }
        )
        .onChange(of: viewModel.phase) { _, phase in
            handlePhase(phase)
        }
        // A changed answer takes the last error away.
        .onChange(of: viewModel.values) { _, _ in viewModel.dismissError() }
        .onChange(of: viewModel.confirmPassword) { _, _ in viewModel.dismissError() }
        .onChange(of: viewModel.selectedServer) { _, _ in viewModel.dismissError() }
        .onDisappear {
            viewModel.cancel()
        }
    }
}

// MARK: - Content
private extension RegistrationScreen {
    var errorMessage: String? {
        if case .error(let message) = viewModel.phase { return message }
        return nil
    }

    /// The server's own words above its form, or its name.
    var formSubtitle: String {
        let instructions = viewModel.form?.instructions.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !instructions.isEmpty { return instructions }
        let title = viewModel.form?.title.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !title.isEmpty { return title }
        return viewModel.serverHost
    }

    func connect() {
        focus = nil
        viewModel.start()
    }

    func submit() {
        guard viewModel.isInputValid, !viewModel.isLoading else { return }
        focus = nil
        viewModel.submit()
    }

    func openLogin() {
        focus = nil
        router.showScreen(.push) { _ in
            LoginScreen(
                viewModel: LoginViewModel(appEnv: appEnv),
                onCompleted: onCompleted
            )
        }
    }

    // MARK: Step one

    var serverBlock: some View {
        VStack(spacing: 8) {
            AuthForm.Group {
                AuthForm.MenuRow(
                    symbol: "server.rack",
                    prompt: String(localized: .registrationServerLabel),
                    elements: viewModel.availableServers,
                    selected: $viewModel.selectedServer,
                    isDisabled: viewModel.isLoading
                )

                if viewModel.isManualServer {
                    AuthForm.Divider()

                    AuthForm.TextRow(
                        symbol: "globe",
                        prompt: String(localized: .registrationManualServerHint),
                        text: $viewModel.customServer,
                        focus: $focus,
                        field: FixedField.customServer,
                        contentType: .URL,
                        keyboardType: .URL,
                        submitLabel: .go,
                        isDisabled: viewModel.isLoading,
                        onSubmit: connect
                    )
                    .onChange(of: viewModel.customServer) { _, _ in
                        viewModel.validateCustomServer()
                        viewModel.dismissError()
                    }
                }
            }

            if viewModel.isManualServer {
                AuthForm.Note(
                    text: viewModel.customServerError ?? String(localized: .registrationManualServerRequirements),
                    isError: viewModel.customServerError != nil
                )
            }

            advancedBlock
        }
    }

    var advancedBlock: some View {
        VStack(spacing: 8) {
            AuthForm.Disclosure(
                title: String(localized: "Login.advanced", defaultValue: "Advanced"),
                isExpanded: $viewModel.showsAdvanced
            )
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 4)

            if viewModel.showsAdvanced {
                AuthForm.Group {
                    AuthForm.TextRow(
                        symbol: "network",
                        prompt: String(localized: "Login.Hint.websocketUrl", defaultValue: "wss://example.com/xmpp-websocket"),
                        text: $viewModel.websocketURL,
                        focus: $focus,
                        field: FixedField.websocketURL,
                        contentType: .URL,
                        keyboardType: .URL,
                        submitLabel: .done,
                        isDisabled: viewModel.isLoading,
                        onSubmit: connect
                    )
                }

                AuthForm.Note(
                    text: viewModel.websocketURLError ?? String(
                        localized: "Login.websocketUrl.info",
                        defaultValue: "Optional. Only when the server publishes no endpoint: wss://example.com/xmpp-websocket"
                    ),
                    isError: viewModel.websocketURLError != nil
                )
            }
        }
    }

    // MARK: Step two

    var formBlock: some View {
        VStack(spacing: 20) {
            ForEach(viewModel.visibleFields) { field in
                fieldView(field)
                    .id(field.variable)
            }
        }
    }

    @ViewBuilder
    func fieldView(_ field: DataFormField) -> some View {
        let header = fieldHeader(field)
        VStack(spacing: 8) {
            switch field.type {
            case "fixed":
                AuthForm.Note(text: field.values.joined(separator: "\n"))

            case "boolean":
                AuthForm.Group {
                    Toggle(isOn: booleanBinding(field.variable)) {
                        Text(header)
                            .font(SharedStyle.Fonts.body2)
                            .foregroundStyle(SharedStyle.Colors.Text.main)
                    }
                    .tint(SharedStyle.Colors.Elements.active)
                    .padding(.horizontal, 16)
                    .frame(minHeight: AuthForm.rowHeight)
                }

            case "list-single" where !field.options.isEmpty:
                AuthForm.FieldLabel(text: header)
                AuthForm.Group {
                    AuthForm.MenuRow(
                        symbol: "list.bullet",
                        prompt: header,
                        elements: field.options.map(RegistrationOption.init),
                        selected: optionBinding(field)
                    )
                }

            case "list-multi" where !field.options.isEmpty:
                AuthForm.FieldLabel(text: header)
                AuthForm.Group {
                    ForEach(Array(field.options.enumerated()), id: \.element.value) { index, option in
                        if index > 0 {
                            AuthForm.Divider()
                        }
                        Toggle(isOn: listValueBinding(option.value, variable: field.variable)) {
                            Text(option.label.isEmpty ? option.value : option.label)
                                .font(SharedStyle.Fonts.body2)
                                .foregroundStyle(SharedStyle.Colors.Text.main)
                        }
                        .tint(SharedStyle.Colors.Elements.active)
                        .padding(.horizontal, 16)
                        .frame(minHeight: AuthForm.rowHeight)
                    }
                }

            case "text-multi", "jid-multi":
                AuthForm.FieldLabel(text: header)
                AuthForm.Group {
                    TextEditor(text: multiValueBinding(field.variable))
                        .focused($focus, equals: field.variable)
                        .font(SharedStyle.Fonts.body2)
                        .foregroundStyle(SharedStyle.Colors.Text.main)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .scrollContentBackground(.hidden)
                        .frame(minHeight: 96)
                        .padding(8)
                }

            case "text-private":
                AuthForm.Group {
                    AuthForm.PasswordRow(
                        prompt: field.variable == "password" ? String(localized: .registrationPasswordHint) : header,
                        text: singleValueBinding(field.variable),
                        focus: $focus,
                        field: field.variable,
                        isNewPassword: field.variable == "password",
                        submitLabel: isLast(field) ? .go : .next,
                        isDisabled: viewModel.isLoading,
                        onSubmit: { focusNext(after: field.variable) }
                    )

                    if field.variable == "password", field.isPassword {
                        AuthForm.Divider()
                        confirmPasswordRow
                    }
                }
                if field.variable == "password", let error = viewModel.confirmPasswordError {
                    AuthForm.Note(text: error, isError: true)
                }

            default:
                if let image = viewModel.media[field.variable] {
                    CaptchaView(image: image, reload: viewModel.retry)
                }
                AuthForm.Group {
                    AuthForm.TextRow(
                        symbol: symbol(for: field),
                        prompt: fieldPrompt(field),
                        text: singleValueBinding(field.variable),
                        focus: $focus,
                        field: field.variable,
                        contentType: contentType(for: field),
                        keyboardType: keyboardType(for: field),
                        submitLabel: isLast(field) ? .go : .next,
                        isDisabled: viewModel.isLoading,
                        onSubmit: { focusNext(after: field.variable) }
                    )
                }
            }

            if !field.description.isEmpty, field.type != "fixed" {
                AuthForm.Note(text: field.description)
            }
        }
    }

    var confirmPasswordRow: some View {
        AuthForm.PasswordRow(
            prompt: String(localized: .registrationConfirmPasswordHint),
            text: $viewModel.confirmPassword,
            focus: $focus,
            field: FixedField.confirmPassword,
            isNewPassword: true,
            submitLabel: focusOrder.last == FixedField.confirmPassword ? .go : .next,
            isDisabled: viewModel.isLoading,
            onSubmit: { focusNext(after: FixedField.confirmPassword) }
        )
    }

    func symbol(for field: DataFormField) -> String {
        let name = field.variable.lowercased()
        if field.variable == viewModel.captchaVariable { return "textformat.abc" }
        if name == "username" { return "person" }
        if name == "email" { return "envelope" }
        if name == "name" || name == "fullname" || name == "first" || name == "last" || name == "nick" { return "person.text.rectangle" }
        if name == "url" { return "link" }
        if field.type == "jid-single" { return "at" }
        return "text.cursor"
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
            // Return on the last field sends the form.
            submit()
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
            } else if focus == nil {
                focus = viewModel.visibleFields.first { $0.type != "fixed" && $0.type != "boolean" }?.variable
            }

        case .completed(let bareJID):
            onCompleted?(bareJID)

        case .idle, .connecting, .submitting, .error:
            break
        }
    }
}

// MARK: - Captcha
private struct CaptchaView: View {
    let image: UIImage
    let reload: () -> Void

    var body: some View {
        HStack(spacing: SharedStyle.Spacing.default) {
            Image(uiImage: image)
                .resizable()
                .scaledToFit()
                .frame(height: 64)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

            Spacer(minLength: 0)

            AuthForm.QuietButton(
                title: String(localized: .registrationCaptchaRefresh),
                symbol: "arrow.clockwise",
                action: reload
            )
        }
    }
}
