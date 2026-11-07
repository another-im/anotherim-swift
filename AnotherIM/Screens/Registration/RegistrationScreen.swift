import SwiftfulRouting
import SwiftUI
import UIKit

/// Sign-up in two steps: choose a server, then answer its form (porting
/// guide A4). The form is the server's XEP-0004 data form, drawn field by
/// field; a CAPTCHA picture sits above its field.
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
    @State private var scrollTarget: String?

    init(viewModel: RegistrationViewModel, onCompleted: ((BareJID) -> Void)? = nil) {
        _viewModel = StateObject(wrappedValue: viewModel)
        self.onCompleted = onCompleted
    }

    var body: some View {
        VStack {
            ScrollView {
                VStack(spacing: SharedStyle.Padding.default) {
                    VStack(alignment: .center, spacing: 32) {
                        titleBlock
                        if viewModel.form == nil {
                            serverBlock
                            connectButton
                        } else {
                            formBlock
                            submitButton
                        }
                        Spacer()
                    }
                    // The top bar is a safe-area inset already: the scroll
                    // view starts under it.
                    .padding(.top, SharedStyle.Spacing.halfBig)
                }
                .padding(.horizontal, SharedStyle.Padding.default)
                .scrollTargetLayout()
            }
            .scrollPosition(id: $scrollTarget)
            .scrollDismissesKeyboard(.interactively)
            .safeAreaInset(edge: .bottom) { Color.clear.frame(height: SharedStyle.Padding.default) }
            .onChange(of: focus) { _, field in
                guard let field else { return }
                var transaction = Transaction()
                transaction.disablesAnimations = true
                withTransaction(transaction) {
                    scrollTarget = field
                }
            }
        }
        .skeleton { viewModel.isLoading }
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
        .onDisappear {
            viewModel.cancel()
        }
    }
}

// MARK: - Content
private extension RegistrationScreen {
    var titleBlock: some View {
        VStack(spacing: SharedStyle.Spacing.default) {
            Text(.registrationTitle)
                .font(SharedStyle.Fonts.head1semibold)
                .foregroundStyle(SharedStyle.Colors.Text.main)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)

            Text(viewModel.form == nil ? String(localized: .registrationSubtitle) : formSubtitle)
                .font(SharedStyle.Fonts.body2)
                .foregroundStyle(SharedStyle.Colors.Text.sub)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)

            if viewModel.form == nil {
                HStack(spacing: SharedStyle.Spacing.medium) {
                    Text(.registrationAlreadyHaveAccount)
                        .font(SharedStyle.Fonts.body2)
                        .foregroundStyle(SharedStyle.Colors.Text.main)

                    Button {
                        router.showScreen(.push) { _ in
                            LoginScreen(
                                viewModel: LoginViewModel(appEnv: appEnv),
                                onCompleted: onCompleted
                            )
                        }
                    } label: {
                        Text(.registrationSignIn)
                            .font(SharedStyle.Fonts.body2)
                            .underline()
                            .foregroundStyle(SharedStyle.Colors.Text.sub)
                            .contentShape(Rectangle())
                    }
                }
            }
        }
    }

    /// The server's own words above its form, or its name.
    var formSubtitle: String {
        let instructions = viewModel.form?.instructions.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !instructions.isEmpty { return instructions }
        let title = viewModel.form?.title.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !title.isEmpty { return title }
        return viewModel.serverHost
    }

    // MARK: Step one

    var serverBlock: some View {
        VStack(spacing: SharedStyle.Input.externalPadding) {
            SharedInputView(header: String(localized: .registrationServerLabel)) {
                UniversalInputCollection.DropDownMenu(
                    prompt: String(localized: .registrationServerLabel),
                    elements: viewModel.availableServers,
                    selected: $viewModel.selectedServer,
                    focus: $focus,
                    fieldType: FixedField.server
                )
            }

            if viewModel.isManualServer {
                SharedInputView(
                    header: String(localized: .registrationManualServerLabel),
                    info: String(localized: .registrationManualServerRequirements)
                ) {
                    UniversalInputCollection.TextField(
                        prompt: String(localized: .registrationManualServerHint),
                        text: $viewModel.customServer,
                        focus: $focus,
                        fieldType: FixedField.customServer,
                        contentType: .URL,
                        keyboardType: .URL,
                        submitLabel: .go,
                        error: $viewModel.customServerError,
                        action: {
                            focus = nil
                            viewModel.start()
                        }
                    )
                    .id(FixedField.customServer)
                    .onChange(of: viewModel.customServer) { _, _ in
                        viewModel.validateCustomServer()
                    }
                }
            }

            advancedBlock
        }
    }

    @ViewBuilder
    var advancedBlock: some View {
        Button {
            withAnimation {
                viewModel.showsAdvanced.toggle()
            }
        } label: {
            HStack(spacing: SharedStyle.Spacing.small) {
                Text(String(localized: "Login.advanced", defaultValue: "Advanced"))
                    .font(SharedStyle.Fonts.body2)
                Image(systemName: viewModel.showsAdvanced ? "chevron.up" : "chevron.down")
                    .font(SharedStyle.Fonts.body3)
            }
            .foregroundStyle(SharedStyle.Colors.Text.sub)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)

        if viewModel.showsAdvanced {
            SharedInputView(
                header: String(localized: "Login.label.websocketUrl", defaultValue: "WebSocket URL"),
                info: String(
                    localized: "Login.websocketUrl.info",
                    defaultValue: "Optional. Only when the server publishes no endpoint: wss://example.com/xmpp-websocket"
                )
            ) {
                UniversalInputCollection.TextField(
                    prompt: String(localized: "Login.Hint.websocketUrl", defaultValue: "wss://example.com/xmpp-websocket"),
                    text: $viewModel.websocketURL,
                    focus: $focus,
                    fieldType: FixedField.websocketURL,
                    contentType: .URL,
                    keyboardType: .URL,
                    submitLabel: .done,
                    error: Binding(get: { viewModel.websocketURLError }, set: { _ in }),
                    action: {
                        focus = nil
                    }
                )
                .id(FixedField.websocketURL)
            }
        }
    }

    var connectButton: some View {
        Button {
            focus = nil
            viewModel.start()
        } label: {
            Text(.loginBtn)
        }
        .buttonStyle(PrimaryButtonStyle())
        .disabled(!viewModel.canConnect)
        .padding(.top)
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
                .font(SharedStyle.Fonts.body2)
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
                .font(SharedStyle.Fonts.body2)
                .foregroundStyle(SharedStyle.Colors.Text.sub)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)

        case "boolean":
            SharedInputView(header: header, info: info) {
                Toggle(isOn: booleanBinding(field.variable)) {
                    Text(header)
                        .font(SharedStyle.Fonts.body2)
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
                VStack(spacing: SharedStyle.Spacing.small) {
                    ForEach(field.options, id: \.value) { option in
                        Toggle(isOn: listValueBinding(option.value, variable: field.variable)) {
                            Text(option.label.isEmpty ? option.value : option.label)
                                .font(SharedStyle.Fonts.body2)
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
                    .font(SharedStyle.Fonts.body2)
                    .foregroundStyle(SharedStyle.Colors.Text.main)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .frame(minHeight: 96)
                    .padding(SharedStyle.Spacing.small)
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
        HStack(spacing: SharedStyle.Spacing.default) {
            Image(uiImage: image)
                .resizable()
                .scaledToFit()
                .frame(height: 80)

            Spacer()

            Button(action: reload) {
                HStack(spacing: SharedStyle.Spacing.default) {
                    Image(systemName: "arrow.circlepath")
                        .frame(width: 44, height: 44)

                    Text(.registrationCaptchaRefresh)
                        .font(SharedStyle.Fonts.body2)
                }
                .foregroundStyle(SharedStyle.Colors.Elements.active)
            }
        }
    }
}
