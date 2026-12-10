import SwiftfulRouting
import SwiftUI

/// The sign-in on the kit, as anotherim-js's sign-in card has it (`views/signin-card.ts`): the provider and
/// Change, the address with the provider after it, Continue on the provider's own page (`OAuthSignIn`) or the
/// password where it has none or "Use address and password" asked for it; after "or", the other ways in
/// (`SignInMethods`), each pushed over this one. A refusal is said over the form in the words the backend's
/// `AuthFailure` gives (a refused downgrade, a pinned certificate, SASL2), a wrong password in the app's own.
///
/// From the welcome Back goes to it; as the add-account sheet it is titled "Add an account", closed by Cancel
/// and by itself once the account connected. One form on every device: a wide window draws it in the column.
struct SignInScreen: View {
    @Environment(\.router) private var router
    @EnvironmentObject private var env: AppEnvironment
    @StateObject private var model: SignInModel
    @FocusState private var focus: Field?

    private enum Field: Hashable {
        case address
        case password
    }

    init(model: @autoclosure @escaping () -> SignInModel) {
        _model = StateObject(wrappedValue: model())
    }

    var body: some View {
        KitForm {
            if model.showsOAuth {
                oauthSections
            } else {
                menuSections
            }
        }
        .signInScreenChrome(title, leading: leading)
        .interactiveDismissDisabled(model.busy || model.showsOAuth)
        .task {
            await model.activate()
        }
        .onChange(of: model.passwordMode) { _, on in
            // the caret goes to the password, or to the address while that is empty (web's `#focusPassword`)
            guard on else { return }
            focus = model.address.trimmingCharacters(in: .whitespaces).isEmpty ? .address : .password
        }
        .onChange(of: model.signedIn) { _, signedIn in
            if let signedIn {
                finished(signedIn)
            }
        }
    }

    private var title: String {
        if !model.showsOAuth, model.context.closable {
            return String(localized: "SignIn.title.addAccount", defaultValue: "Add an account")
        }
        return String(localized: "SignIn.title", defaultValue: "Sign in")
    }

    /// the provider's page under way: Cancel stops it; the sheet's Cancel closes it; Back not while signing in
    private var leading: SignInLeading {
        if model.showsOAuth {
            return .cancel { model.cancelOAuth() }
        }
        if model.context.closable {
            return model.busy ? .none : .cancel(cancel)
        }
        return model.busy ? .none : .back
    }

    private func cancel() {
        model.stop()
        router.dismissEnvironment()
    }

    /// the sheet closes; the welcome is replaced by the root screen on its own
    private func finished(_: BareJID) {
        if model.context.closable {
            router.dismissEnvironment()
        }
    }
}

// MARK: - The menu

private extension SignInScreen {
    @ViewBuilder
    var menuSections: some View {
        let methods = model.methods
        if !model.error.isEmpty {
            Section {
                SignInProblem(text: model.error)
            }
        }
        if methods.contains(.oauth) {
            Section {
                SignInProviderRow(provider: model.provider, isEnabled: !model.busy, onChange: openProvider)
            }
            KitSection(note: nil) {
                addressRow
                if model.withPassword {
                    passwordField
                }
            }
            if let notes = addressNotes {
                Section {
                    notes
                }
                .listSectionSpacing(.compact)
            }
            goSection
        }
        let others = model.otherWays
        if !others.isEmpty {
            KitSection(title: methods.contains(.oauth) ? String(localized: "SignIn.or", defaultValue: "or") : nil) {
                ForEach(others, id: \.self) { way in
                    wayRow(way)
                }
            }
        }
        if methods.contains(.register), !model.context.intro {
            Section {
                ViewThatFits {
                    HStack(spacing: SharedStyle.Space.x4) { noAccount }
                    VStack(spacing: SharedStyle.Space.x4) { noAccount }
                }
                .font(SharedStyle.Fonts.subheadline)
                .frame(maxWidth: .infinity)
            }
            .listRowBackground(Color.clear)
        }
        if methods.allSatisfy({ $0 == .restore }) {
            Section {
                Text(String(localized: "SignIn.noWays", defaultValue: "This build offers no way to add an account here."))
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
            }
        }
    }

    @ViewBuilder
    var noAccount: some View {
        Text(String(localized: "SignIn.noAccount", defaultValue: "Don't have a chat account?"))
            .foregroundStyle(SharedStyle.Colors.Text.sub)
        Button(String(localized: "SignIn.register", defaultValue: "Create an account"), action: openRegistration)
            .buttonStyle(.borderless)
            .fontWeight(.semibold)
            .tint(SharedStyle.Colors.Elements.active)
            .disabled(model.busy)
    }

    var addressRow: some View {
        HStack(spacing: 0) {
            TextField(String(localized: "SignIn.address.placeholder", defaultValue: "Username"), text: $model.address)
                .font(SharedStyle.Fonts.body)
                .textContentType(.username)
                .keyboardType(.emailAddress)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(model.withPassword ? .next : .continue)
                .focused($focus, equals: .address)
                .onSubmit {
                    if model.withPassword {
                        focus = .password
                    } else {
                        model.continueOnProvider()
                    }
                }
                .disabled(model.busy)
                .accessibilityIdentifier("signIn.address")
            if !model.address.contains("@") {
                Text(verbatim: "@\(model.provider)")
                    .font(SharedStyle.Fonts.body)
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
                    .lineLimit(1)
                    .truncationMode(.head)
                    .accessibilityHidden(true)
            }
        }
        .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
    }

    var passwordField: some View {
        SecureField(String(localized: "SignIn.password.placeholder", defaultValue: "Password"), text: $model.password)
            .font(SharedStyle.Fonts.body)
            .textContentType(.password)
            .submitLabel(.go)
            .focused($focus, equals: .password)
            .onSubmit { model.signInWithPassword() }
            .disabled(model.busy)
    }

    /// what is wrong with the address, the notice and the hand-set connection's problem, under the fields
    var addressNotes: AnyView? {
        var lines: [(String, Bool)] = []
        if !model.addressProblem.isEmpty { lines.append((model.addressProblem, true)) }
        if !model.notice.isEmpty { lines.append((model.notice, false)) }
        if model.withPassword, let problem = model.endpointProblem { lines.append((problem, true)) }
        guard !lines.isEmpty else { return nil }
        return AnyView(
            VStack(alignment: .leading, spacing: SharedStyle.Space.x4) {
                ForEach(lines.indices, id: \.self) { index in
                    Text(lines[index].0)
                        .foregroundStyle(lines[index].1 ? SharedStyle.Colors.Status.red : SharedStyle.Colors.Text.sub)
                }
            }
            .font(SharedStyle.Fonts.sectionNote)
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 0, leading: SharedStyle.Space.x20, bottom: 0, trailing: SharedStyle.Space.x20))
        )
    }

    /// the one prominent button, Return's on a keyboard: Sign in, or Continue on the provider, its hint under it
    var goSection: some View {
        KitSection(note: model.withPassword ? nil : String(localized: "SignIn.oauth.hint", defaultValue: "You type your password on your provider’s own page, not here.")) {
            VStack(spacing: SharedStyle.Space.x8) {
                goButton
                    .keyboardShortcut(.defaultAction)
                if !model.withPassword, model.methods.contains(.options) {
                    Button(String(localized: "SignIn.usePassword", defaultValue: "Use address and password")) {
                        model.passwordMode = true
                    }
                    .buttonStyle(.borderless)
                    .font(SharedStyle.Fonts.subheadline.weight(.semibold))
                    .tint(SharedStyle.Colors.Elements.active)
                    .frame(minHeight: SharedStyle.Size.hitTarget)
                    .accessibilityIdentifier("signIn.usePassword")
                }
            }
            .signInButtonRow()
        }
    }

    @ViewBuilder
    var goButton: some View {
        if model.withPassword {
            Button {
                focus = nil
                model.signInWithPassword()
            } label: {
                SignInButtonLabel(
                    title: model.signingIn
                        ? String(localized: "SignIn.connecting", defaultValue: "Connecting…")
                        : String(localized: "SignIn.signIn", defaultValue: "Sign in"),
                    isWorking: model.signingIn
                )
            }
            .buttonStyle(.kitPrimary)
            .disabled(!model.canSignIn)
            .accessibilityIdentifier("signIn.password")
        } else {
            Button {
                focus = nil
                model.continueOnProvider()
            } label: {
                SignInButtonLabel(
                    title: String(localized: "SignIn.continueOn", defaultValue: "Continue on \(model.provider)"),
                    systemImage: "arrow.up.forward.app"
                )
            }
            .buttonStyle(.kitPrimary)
            .disabled(!model.canContinue)
            .accessibilityIdentifier("signIn.continueOnProvider")
        }
    }

    func wayRow(_ way: SignInMethod) -> some View {
        KitNavigationRow {
            open(way)
        } label: {
            switch way {
            case .qrCode:
                KitRow(String(localized: "SignIn.way.qr", defaultValue: "Sign in with a QR code"), systemImage: "qrcode.viewfinder", tint: Color(.systemBlue), showsChevron: true)

            case .restore:
                KitRow(String(localized: "SignIn.way.restore", defaultValue: "Restore a backup"), systemImage: "externaldrive", tint: Color(.systemGray), showsChevron: true)

            case .sso:
                KitRow(String(localized: "SignIn.way.sso", defaultValue: "Sign in through your organisation"), systemImage: "building.2", tint: Color(.systemTeal), showsChevron: true)

            default:
                EmptyView()
            }
        }
        .disabled(model.busy)
    }
}

// MARK: - The provider's page

private extension SignInScreen {
    /// from Continue until the account connected: what the provider's page is doing, and what is left after a failure
    @ViewBuilder
    var oauthSections: some View {
        let account = model.oauth.account?.rawValue ?? ""
        let server = model.oauth.account?.domain ?? model.provider
        Section {
            VStack(alignment: .leading, spacing: SharedStyle.Space.x12) {
                Text(account)
                    .font(SharedStyle.Fonts.headline)
                    .lineLimit(1)
                    .truncationMode(.middle)
                switch model.oauth.stage {
                case .asking:
                    progress(String(localized: "SignIn.oauth.asking", defaultValue: "Asking \(server) how to sign in…"))

                case .browser:
                    Text(String(localized: "SignIn.oauth.browser", defaultValue: "Finish signing in on your provider’s page in the browser, then come back here."))
                        .foregroundStyle(SharedStyle.Colors.Text.sub)

                case .finishing, .done:
                    progress(String(localized: "SignIn.oauth.finishing", defaultValue: "Signing in…"))

                case .error(let error):
                    SignInProblem(text: error)

                case .idle, .unsupported:
                    EmptyView()
                }
            }
            .font(SharedStyle.Fonts.body)
            .padding(.vertical, SharedStyle.Space.x4)
            .accessibilityElement(children: .combine)
        }
        if case .error = model.oauth.stage {
            Section {
                VStack(spacing: SharedStyle.Space.x12) {
                    Button(String(localized: "SignIn.oauth.tryAgain", defaultValue: "Try again")) {
                        model.retryOAuth()
                    }
                    .buttonStyle(.kitPrimary)
                    Button(String(localized: "SignIn.oauth.withPassword", defaultValue: "Sign in with a password")) {
                        model.usePassword()
                    }
                    .buttonStyle(.kitSecondary)
                }
                .signInButtonRow()
            }
        }
    }

    func progress(_ text: String) -> some View {
        HStack(spacing: SharedStyle.Space.x12) {
            ProgressView()
            Text(text)
                .foregroundStyle(SharedStyle.Colors.Text.sub)
        }
    }
}

// MARK: - The ways in

private extension SignInScreen {
    func open(_ way: SignInMethod) {
        switch way {
        case .qrCode:
            router.showScreen(.push) { _ in
                DeviceLinkScanScreen(env: env, onSignedIn: finished)
            }

        case .restore:
            router.showScreen(.push) { _ in
                SignInRestoreScreen(env: env)
            }

        case .sso:
            router.showScreen(.push) { _ in
                SsoSignInScreen(env: env, onCompleted: finished)
            }

        case .register:
            openRegistration()

        case .oauth, .options:
            break
        }
    }

    func openProvider() {
        focus = nil
        model.openingProvider()
        router.showScreen(.push) { _ in
            SignInProviderScreen(model: model)
        }
    }

    func openRegistration() {
        router.showScreen(.push) { _ in
            RegistrationScreen(
                viewModel: RegistrationViewModel(appEnv: env),
                signIn: model,
                onCompleted: finished
            )
        }
    }
}
