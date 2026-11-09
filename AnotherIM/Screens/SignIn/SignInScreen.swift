import SwiftfulRouting
import SwiftUI

/// The sign-in menu and its OAuth screen, as anotherim-js's sign-in card
/// draws them (`views/signin-card.ts`), in the system's own form: the
/// provider and *Change*, the address with the provider after it, and
/// *Continue on <provider>* (the provider's own page, `OAuthSignIn`), or the
/// password where the provider has no page or *Use address and password*
/// asked for it; then, after "or", the other ways in (`SignInMethods`),
/// each a screen of its own pushed over this one, whose Back comes here.
///
/// Opened from the welcome's *I have an account* (Back is the welcome's
/// then), and as the add-account sheet (web's `views/add-account.ts`):
/// titled "Add an account", without the QR code or the restore, closed by
/// Cancel, and closed by itself once an account connected. On the welcome
/// the root screen moves on by itself when the account connects.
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
        Form {
            if model.showsOAuth {
                oauthScreen
            } else {
                menu
            }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.large)
        .toolbar(.visible, for: .navigationBar)
        // The OAuth screen's way back is Cancel, which stops the sign-in;
        // a password sign-in under way is not left behind.
        .navigationBarBackButtonHidden(model.showsOAuth || model.busy)
        .toolbar {
            if model.showsOAuth {
                ToolbarItem(placement: .cancellationAction) {
                    Button(.globalCancel) {
                        model.cancelOAuth()
                    }
                }
            } else if model.context.closable {
                ToolbarItem(placement: .cancellationAction) {
                    Button(.globalCancel) {
                        model.stop()
                        router.dismissEnvironment()
                    }
                    .disabled(model.busy)
                }
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .interactiveDismissDisabled(model.busy || model.showsOAuth)
        .task {
            await model.activate()
        }
        .onChange(of: model.passwordMode) { _, on in
            // The password field came up: the caret goes into it, or into
            // the address while that is empty (web's `#focusPassword`).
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

    /// An account connected: the sheet closes; the welcome is replaced by
    /// the root screen on its own.
    private func finished(_: BareJID) {
        if model.context.closable {
            router.dismissEnvironment()
        }
    }
}

// MARK: - The menu

private extension SignInScreen {
    @ViewBuilder
    var menu: some View {
        let methods = model.methods
        if !model.error.isEmpty {
            Section {
                Label(model.error, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
                    .accessibilityAddTraits(.isStaticText)
            }
        }
        if methods.contains(.oauth) {
            Section {
                providerRow
            }
            addressSection
            goSection
        }
        let others = model.otherWays
        if !others.isEmpty {
            Section {
                ForEach(others, id: \.self) { way in
                    wayRow(way)
                }
            } header: {
                if methods.contains(.oauth) {
                    Text(String(localized: "SignIn.or", defaultValue: "or"))
                }
            }
        }
        if methods.contains(.register), !model.context.intro {
            Section {
                // "Don't have a chat account? Create an account", one line
                // under the ways in, as on the web's menu.
                ViewThatFits {
                    HStack(spacing: 4) {
                        noAccount
                    }
                    VStack(spacing: 4) {
                        noAccount
                    }
                }
                .font(.subheadline)
                .frame(maxWidth: .infinity)
            }
            .listRowBackground(Color.clear)
        }
        if methods.allSatisfy({ $0 == .restore }) {
            Section {
                Text(String(localized: "SignIn.noWays", defaultValue: "This build offers no way to add an account here."))
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    var noAccount: some View {
        Text(String(localized: "SignIn.noAccount", defaultValue: "Don't have a chat account?"))
            .foregroundStyle(.secondary)
        Button(String(localized: "SignIn.register", defaultValue: "Create an account")) {
            openRegistration()
        }
        .buttonStyle(.borderless)
        .fontWeight(.semibold)
        .disabled(model.busy)
    }

    /// The provider, its mark and Change: the menu's first row.
    var providerRow: some View {
        HStack(spacing: 12) {
            ProviderMark(server: model.provider)
            VStack(alignment: .leading, spacing: 2) {
                Text(model.provider)
                    .font(.headline)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(String(localized: "SignIn.provider", defaultValue: "Provider"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Button(String(localized: "SignIn.provider.change", defaultValue: "Change")) {
                openProvider()
            }
            .buttonStyle(.borderless)
            .disabled(model.busy)
        }
        .accessibilityElement(children: .combine)
    }

    var addressSection: some View {
        Section {
            HStack(spacing: 0) {
                TextField(String(localized: "SignIn.address.placeholder", defaultValue: "Username"), text: $model.address)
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
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .accessibilityHidden(true)
                }
            }
            // The separator under the whole row, not from the suffix on.
            .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
            if model.withPassword {
                SecureField(String(localized: "SignIn.password.placeholder", defaultValue: "Password"), text: $model.password)
                    .textContentType(.password)
                    .submitLabel(.go)
                    .focused($focus, equals: .password)
                    .onSubmit {
                        model.signInWithPassword()
                    }
                    .disabled(model.busy)
            }
        } footer: {
            VStack(alignment: .leading, spacing: 4) {
                if !model.addressProblem.isEmpty {
                    Text(model.addressProblem)
                        .foregroundStyle(.red)
                }
                if !model.notice.isEmpty {
                    Text(model.notice)
                }
                if model.withPassword, let problem = model.endpointProblem {
                    Text(problem)
                        .foregroundStyle(.red)
                }
            }
        }
    }

    /// Sign in with the password, or Continue on the provider's page.
    var goSection: some View {
        Section {
            if model.withPassword {
                Button {
                    focus = nil
                    model.signInWithPassword()
                } label: {
                    HStack(spacing: 8) {
                        if model.signingIn {
                            ProgressView()
                        }
                        Text(model.signingIn
                            ? String(localized: "SignIn.connecting", defaultValue: "Connecting…")
                            : String(localized: "SignIn.signIn", defaultValue: "Sign in"))
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(!model.canSignIn)
                .accessibilityIdentifier("signIn.password")
            } else {
                Button {
                    focus = nil
                    model.continueOnProvider()
                } label: {
                    Label(
                        String(localized: "SignIn.continueOn", defaultValue: "Continue on \(model.provider)"),
                        systemImage: "arrow.up.forward.app"
                    )
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(!model.canContinue)
                .accessibilityIdentifier("signIn.continueOnProvider")
            }
        } footer: {
            if !model.withPassword {
                VStack(alignment: .leading, spacing: 10) {
                    Text(String(localized: "SignIn.oauth.hint", defaultValue: "You type your password on your provider’s own page, not here."))
                    if model.methods.contains(.options) {
                        Button(String(localized: "SignIn.usePassword", defaultValue: "Use address and password")) {
                            model.passwordMode = true
                        }
                        .font(.footnote.weight(.semibold))
                        .accessibilityIdentifier("signIn.usePassword")
                    }
                }
            }
        }
        .listRowInsets(EdgeInsets())
        .listRowBackground(Color.clear)
    }

    /// One of the ways in after "or": a row that opens its screen.
    func wayRow(_ way: SignInMethod) -> some View {
        Button {
            open(way)
        } label: {
            HStack {
                switch way {
                case .qrCode:
                    Label(String(localized: "SignIn.way.qr", defaultValue: "Sign in with a QR code"), systemImage: "qrcode.viewfinder")

                case .restore:
                    Label(String(localized: "SignIn.way.restore", defaultValue: "Restore a backup"), systemImage: "externaldrive")

                case .sso:
                    Label(String(localized: "SignIn.way.sso", defaultValue: "Sign in through your organisation"), systemImage: "building.2")

                default:
                    EmptyView()
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .foregroundStyle(.primary)
        .disabled(model.busy)
    }
}

// MARK: - The OAuth screen

private extension SignInScreen {
    /// From Continue until the account connected: what the provider's page
    /// is doing, and what is left when it failed (web's `#oauthScreen`).
    @ViewBuilder
    var oauthScreen: some View {
        let account = model.oauth.account?.rawValue ?? ""
        let server = model.oauth.account?.domain ?? model.provider
        Section {
            VStack(alignment: .leading, spacing: 10) {
                Text(account)
                    .font(.headline)
                    .lineLimit(1)
                    .truncationMode(.middle)
                switch model.oauth.stage {
                case .asking:
                    progress(String(localized: "SignIn.oauth.asking", defaultValue: "Asking \(server) how to sign in…"))

                case .browser:
                    Text(String(localized: "SignIn.oauth.browser", defaultValue: "Finish signing in on your provider’s page in the browser, then come back here."))
                        .foregroundStyle(.secondary)

                case .finishing, .done:
                    progress(String(localized: "SignIn.oauth.finishing", defaultValue: "Signing in…"))

                case .error(let error):
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)

                case .idle, .unsupported:
                    EmptyView()
                }
            }
            .padding(.vertical, 4)
            .accessibilityElement(children: .combine)
        }
        if case .error = model.oauth.stage {
            Section {
                VStack(spacing: 12) {
                    Button {
                        model.retryOAuth()
                    } label: {
                        Text(String(localized: "SignIn.oauth.tryAgain", defaultValue: "Try again"))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    Button {
                        model.usePassword()
                    } label: {
                        Text(String(localized: "SignIn.oauth.withPassword", defaultValue: "Sign in with a password"))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                }
                .controlSize(.large)
            }
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
        }
    }

    func progress(_ text: String) -> some View {
        HStack(spacing: 10) {
            ProgressView()
            Text(text)
                .foregroundStyle(.secondary)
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

/// The provider's mark: our logo for another.im, the first letter in a
/// circle for any other (web's `#mark`).
struct ProviderMark: View {
    let server: String
    @ScaledMetric(relativeTo: .headline) private var size: CGFloat = 36

    var body: some View {
        Group {
            if server == SignInMethods.defaultServer {
                Image(.logo)
                    .resizable()
                    .scaledToFit()
            } else {
                Text(verbatim: String(server.first ?? "?").uppercased())
                    .font(.headline)
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Circle().fill(Color.accentColor))
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}
