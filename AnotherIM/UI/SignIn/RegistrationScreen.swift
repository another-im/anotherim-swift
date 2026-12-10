import SwiftfulRouting
import SwiftUI
import UIKit

/// "Create an account" (web's `#register`): the provider and Change first, the provider asked at once what it
/// needs, then its XEP-0004 form field by field, each a section with its label over it and its description under
/// it, a CAPTCHA picture over its field. A change of provider asks the new one. Back is the screen it came from.
struct RegistrationScreen: View {
    @Environment(\.router) private var router
    @EnvironmentObject private var appEnv: AppEnvironment
    @StateObject private var viewModel: RegistrationViewModel
    /// the sign-in's, for its provider: the menu's own when opened from it, else one made for this screen
    @StateObject private var signIn: SignInModel
    private let onCompleted: ((BareJID) -> Void)?

    private static let confirmPasswordField = "#confirmPassword"

    @FocusState private var focus: String?

    init(viewModel: @autoclosure @escaping () -> RegistrationViewModel, signIn: @autoclosure @escaping () -> SignInModel, onCompleted: ((BareJID) -> Void)? = nil) {
        _viewModel = StateObject(wrappedValue: viewModel())
        _signIn = StateObject(wrappedValue: signIn())
        self.onCompleted = onCompleted
    }

    private var isSubmitting: Bool {
        viewModel.phase == .submitting
    }

    var body: some View {
        KitForm {
            Section {
                SignInProviderRow(provider: signIn.provider, isEnabled: !isSubmitting) {
                    focus = nil
                    signIn.openingProvider()
                    router.showScreen(.push) { _ in
                        SignInProviderScreen(model: signIn)
                    }
                }
            } footer: {
                if viewModel.form != nil {
                    KitSectionNote(text: formSubtitle)
                }
            }
            if viewModel.form == nil {
                askingSection
            } else {
                ForEach(viewModel.visibleFields) { field in
                    fieldSection(field)
                    if field.variable == "password", field.isPassword {
                        confirmPasswordSection
                    }
                }
                submitSection
            }
        }
        .disabled(isSubmitting)
        .signInScreenChrome(String(localized: "SignIn.register", defaultValue: "Create an account"), backHidden: isSubmitting)
        .onChange(of: viewModel.phase) { _, phase in
            handlePhase(phase)
        }
        .onAppear {
            // asked on opening, and on coming back from the provider screen, which ended the session
            ask()
        }
        .onDisappear {
            viewModel.cancel()
        }
    }

    private func ask() {
        guard viewModel.form == nil, viewModel.phase == .idle else { return }
        viewModel.ask(signIn.provider, endpoint: signIn.endpoint)
    }

    /// the server's own words over its form, or its name
    private var formSubtitle: String {
        let instructions = viewModel.form?.instructions.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !instructions.isEmpty { return instructions }
        let title = viewModel.form?.title.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !title.isEmpty { return title }
        return viewModel.serverHost
    }
}

// MARK: - Sections

private extension RegistrationScreen {
    @ViewBuilder
    var askingSection: some View {
        if viewModel.phase == .connecting {
            Section {
                HStack(spacing: SharedStyle.Space.x12) {
                    ProgressView()
                    Text(String(localized: "SignIn.register.asking", defaultValue: "Asking \(viewModel.serverHost) what it needs…"))
                        .font(SharedStyle.Fonts.body)
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                }
            }
        } else {
            KitSection(note: String(localized: "SignIn.register.blurb", defaultValue: "Not every server hands out accounts; the default one does.")) {
                Button(String(localized: "SignIn.register.tryAgain", defaultValue: "Try again")) {
                    viewModel.ask(signIn.provider, endpoint: signIn.endpoint)
                }
                .buttonStyle(.kitPrimary)
                .disabled(!SignInMethods.validServer(signIn.provider))
                .signInButtonRow()
            }
        }
    }

    var submitSection: some View {
        Section {
            VStack(spacing: SharedStyle.Space.x8) {
                Button {
                    focus = nil
                    viewModel.submit()
                } label: {
                    SignInButtonLabel(title: String(localized: .registrationBtn), isWorking: isSubmitting)
                }
                .buttonStyle(.kitPrimary)
                .disabled(!viewModel.isInputValid || viewModel.isLoading)
                .keyboardShortcut(.defaultAction)
                if viewModel.canChooseChallenge {
                    // a server offering both a proof of work and a picture: the work unless the picture is wanted
                    Button(viewModel.usesPicture
                        ? String(localized: "Registration.challenge.pow", defaultValue: "Skip the picture")
                        : String(localized: "Registration.challenge.picture", defaultValue: "Solve a picture instead")) {
                        focus = nil
                        viewModel.usePicture(!viewModel.usesPicture)
                    }
                    .buttonStyle(.borderless)
                    .font(SharedStyle.Fonts.subheadline.weight(.semibold))
                    .tint(SharedStyle.Colors.Elements.active)
                    .frame(minHeight: SharedStyle.Size.hitTarget)
                }
            }
            .signInButtonRow()
        }
    }

    @ViewBuilder
    func fieldSection(_ field: DataFormField) -> some View {
        let header = fieldHeader(field)
        let note = field.description.isEmpty ? nil : field.description
        switch field.type {
        case "fixed":
            Section {
                Text(field.values.joined(separator: "\n"))
                    .font(SharedStyle.Fonts.subheadline)
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
                    .listRowBackground(Color.clear)
            }

        case "boolean":
            KitSection(note: note) {
                KitToggleRow(title: header, isOn: booleanBinding(field.variable))
            }

        case "list-single" where !field.options.isEmpty:
            KitSection(note: note) {
                Picker(header, selection: optionBinding(field)) {
                    Text(verbatim: "—").tag(String?.none)
                    ForEach(field.options, id: \.value) { option in
                        Text(option.label.isEmpty ? option.value : option.label).tag(String?.some(option.value))
                    }
                }
                .font(SharedStyle.Fonts.body)
            }

        case "list-multi" where !field.options.isEmpty:
            KitSection(title: header, note: note) {
                ForEach(field.options, id: \.value) { option in
                    KitToggleRow(title: option.label.isEmpty ? option.value : option.label, isOn: listValueBinding(option.value, variable: field.variable))
                }
            }

        case "text-multi", "jid-multi":
            KitSection(title: header, note: note) {
                TextField(header, text: multiValueBinding(field.variable), axis: .vertical)
                    .font(SharedStyle.Fonts.body)
                    .lineLimit(3...)
                    .focused($focus, equals: field.variable)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .id(field.variable)
            }

        case "text-private":
            KitSection(title: header, note: note) {
                SecureField(field.variable == "password" ? String(localized: .registrationPasswordHint) : header, text: singleValueBinding(field.variable))
                    .font(SharedStyle.Fonts.body)
                    .textContentType(field.variable == "password" ? .newPassword : .password)
                    .focused($focus, equals: field.variable)
                    .submitLabel(.next)
                    .onSubmit { focusNext(after: field.variable) }
                    .id(field.variable)
            }

        default:
            KitSection(title: header, note: note) {
                if let image = viewModel.media[field.variable] {
                    captcha(image)
                }
                TextField(fieldPrompt(field), text: singleValueBinding(field.variable))
                    .font(SharedStyle.Fonts.body)
                    .textContentType(contentType(for: field))
                    .keyboardType(keyboardType(for: field))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .focused($focus, equals: field.variable)
                    .submitLabel(isLast(field) ? .done : .next)
                    .onSubmit { focusNext(after: field.variable) }
                    .id(field.variable)
            }
        }
    }

    var confirmPasswordSection: some View {
        Section {
            SecureField(String(localized: .registrationConfirmPasswordHint), text: $viewModel.confirmPassword)
                .font(SharedStyle.Fonts.body)
                .textContentType(.newPassword)
                .focused($focus, equals: Self.confirmPasswordField)
                .submitLabel(.next)
                .onSubmit { focusNext(after: Self.confirmPasswordField) }
                .id(Self.confirmPasswordField)
        } header: {
            KitSectionTitle(text: String(localized: .registrationConfirmPasswordLabel))
        } footer: {
            if let error = viewModel.confirmPasswordError {
                KitSectionNote(text: error, isProblem: true)
            }
        }
    }

    /// the CAPTCHA's picture and a new one
    func captcha(_ image: UIImage) -> some View {
        HStack(spacing: SharedStyle.Space.x12) {
            Image(uiImage: image)
                .resizable()
                .scaledToFit()
                .frame(maxHeight: SharedStyle.scaled(80))
                .accessibilityLabel(String(localized: .registrationCaptchaLabel))
            Spacer(minLength: 0)
            Button(action: viewModel.retry) {
                Label(String(localized: .registrationCaptchaRefresh), systemImage: "arrow.circlepath")
                    .font(SharedStyle.Fonts.subheadline)
                    .frame(minHeight: SharedStyle.Size.hitTarget)
            }
            .buttonStyle(.borderless)
            .tint(SharedStyle.Colors.Elements.active)
        }
    }
}

// MARK: - Fields

private extension RegistrationScreen {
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

    /// the fields Next walks through, the confirmation after the password
    var focusOrder: [String] {
        var order: [String] = []
        for field in viewModel.visibleFields where field.type != "fixed" && field.type != "boolean" {
            order.append(field.variable)
            if field.variable == "password", field.isPassword {
                order.append(Self.confirmPasswordField)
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

    func optionBinding(_ field: DataFormField) -> Binding<String?> {
        Binding(
            get: {
                guard let current = viewModel.values[field.variable]?.first,
                      field.options.contains(where: { $0.value == current })
                else { return nil }
                return current
            },
            set: { viewModel.values[field.variable] = $0.map { [$0] } ?? [] }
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

    func handlePhase(_ phase: RegistrationPhase) {
        switch phase {
        case .ready:
            // a fresh form after a retry: the answers are back, only the CAPTCHA is blank
            if let captcha = viewModel.captchaVariable, viewModel.value(for: captcha).isEmpty, !viewModel.value(for: "username").isEmpty {
                focus = captcha
            } else {
                focus = viewModel.visibleFields.first { $0.type != "fixed" && $0.type != "boolean" }?.variable
            }

        case .error(let message):
            let canRetry = viewModel.form != nil
            router.showAlert(.alert, title: String(localized: .globalError), subtitle: message) {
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
