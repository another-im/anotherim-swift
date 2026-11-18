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
    @Environment(\.horizontalSizeClass) private var sizeClass
    @FocusState private var focus: Field?

    private enum Field: Hashable {
        case address
        case password
    }

    init(model: @autoclosure @escaping () -> SignInModel) {
        _model = StateObject(wrappedValue: model())
    }

    var body: some View {
        Group {
            if SignInColumn.isWide(sizeClass) {
                column
            } else {
                form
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

    /// The phone's: a form under the bar, its Back or Cancel in the bar.
    private var form: some View {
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
                        cancel()
                    }
                    .disabled(model.busy)
                }
            }
        }
    }

    private func cancel() {
        model.stop()
        router.dismissEnvironment()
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
            SharedSection {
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
                    HStack(spacing: SharedStyle.Space.x4) {
                        noAccount
                    }
                    VStack(spacing: SharedStyle.Space.x4) {
                        noAccount
                    }
                }
                .font(SharedStyle.Fonts.subheadline)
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
        HStack(spacing: SharedStyle.Space.x12) {
            ProviderMark(server: model.provider)
            VStack(alignment: .leading, spacing: SharedStyle.Space.x2) {
                Text(model.provider)
                    .font(SharedStyle.Fonts.headline)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(String(localized: "SignIn.provider", defaultValue: "Provider"))
                    .font(SharedStyle.Fonts.caption)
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
        SharedSection {
            HStack(spacing: 0) {
                addressField
                if let suffix = addressSuffix {
                    Text(verbatim: suffix)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .accessibilityHidden(true)
                }
            }
            // The separator under the whole row, not from the suffix on.
            .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
            if model.withPassword {
                passwordField
            }
        } footer: {
            addressNotes
        }
    }

    /// The provider after a username with none of its own.
    var addressSuffix: String? {
        model.address.contains("@") ? nil : "@\(model.provider)"
    }

    var addressField: some View {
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
    }

    var passwordField: some View {
        SecureField(String(localized: "SignIn.password.placeholder", defaultValue: "Password"), text: $model.password)
            .textContentType(.password)
            .submitLabel(.go)
            .focused($focus, equals: .password)
            .onSubmit {
                model.signInWithPassword()
            }
            .disabled(model.busy)
    }

    /// What is wrong with the address, and the notice, under the fields.
    var addressNotes: some View {
        VStack(alignment: .leading, spacing: SharedStyle.Space.x4) {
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

    /// Sign in with the password, or Continue on the provider's page.
    var goSection: some View {
        SharedSection {
            goButton
                .controlSize(.large)
        } footer: {
            if !model.withPassword {
                VStack(alignment: .leading, spacing: SharedStyle.Space.x12) {
                    oauthHint
                    usePasswordButton
                        .font(SharedStyle.Fonts.footnote.weight(.semibold))
                }
            }
        }
        .listRowInsets(EdgeInsets())
        .listRowBackground(Color.clear)
    }

    /// The menu's one prominent button: Sign in, or Continue on the
    /// provider; Return's in a wide window.
    @ViewBuilder
    var goButton: some View {
        if model.withPassword {
            Button {
                focus = nil
                model.signInWithPassword()
            } label: {
                HStack(spacing: SharedStyle.Space.x8) {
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
            .disabled(!model.canContinue)
            .accessibilityIdentifier("signIn.continueOnProvider")
        }
    }

    var oauthHint: some View {
        Text(String(localized: "SignIn.oauth.hint", defaultValue: "You type your password on your provider’s own page, not here."))
    }

    @ViewBuilder
    var usePasswordButton: some View {
        if model.methods.contains(.options) {
            Button(String(localized: "SignIn.usePassword", defaultValue: "Use address and password")) {
                model.passwordMode = true
            }
            .accessibilityIdentifier("signIn.usePassword")
        }
    }

    /// One of the ways in after "or": a row that opens its screen.
    func wayRow(_ way: SignInMethod) -> some View {
        Button {
            open(way)
        } label: {
            HStack {
                wayLabel(way)
                Spacer()
                Image(systemName: "chevron.right")
                    .font(SharedStyle.Fonts.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .foregroundStyle(.primary)
        .disabled(model.busy)
    }

    @ViewBuilder
    func wayLabel(_ way: SignInMethod) -> some View {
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
    }
}

// MARK: - The wide window's column

private extension SignInScreen {
    /// The Mac's and the iPad's: the menu in a column in the middle of the
    /// window, our logo and the title over it, as anotherim-js's desktop
    /// window has the card; no bar, Back or Cancel in the window's corner.
    var column: some View {
        GeometryReader { proxy in
            ScrollView {
                VStack(spacing: SharedStyle.Space.x16) {
                    columnHead
                    if model.showsOAuth {
                        oauthColumn
                    } else {
                        menuColumn
                    }
                }
                .frame(maxWidth: SignInColumn.width)
                .padding(.horizontal, SharedStyle.Space.x20)
                .padding(.vertical, SharedStyle.Space.x24)
                .frame(maxWidth: .infinity, minHeight: proxy.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            HStack {
                columnBack
                Spacer()
            }
            .padding(.horizontal, SharedStyle.Space.x16)
            .padding(.top, SharedStyle.Space.x8)
        }
        .controlSize(.large)
        .background(Color(.systemBackground).ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
    }

    /// The OAuth screen's Cancel stops the sign-in; the sheet's closes it;
    /// the welcome's Back goes back to it, not while a sign-in is under way.
    @ViewBuilder
    var columnBack: some View {
        if model.showsOAuth {
            SignInBackButton(kind: .cancel) {
                model.cancelOAuth()
            }
        } else if model.context.closable {
            SignInBackButton(kind: .cancel, action: cancel)
                .disabled(model.busy)
        } else if !model.busy {
            SignInBackButton(kind: .back) {
                router.dismissScreen()
            }
        }
    }

    var columnHead: some View {
        VStack(spacing: SharedStyle.Space.x12) {
            Image(.logo)
                .resizable()
                .scaledToFit()
                .frame(width: SharedStyle.isMac ? 64 : 80, height: SharedStyle.isMac ? 64 : 80)
                .accessibilityHidden(true)
            Text(title)
                .font(SharedStyle.Fonts.title.bold())
                .multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)
        }
        .padding(.bottom, SharedStyle.Space.x8)
    }

    /// The menu in web's order: the provider, the address, the button and
    /// its hint, "or", the other ways in, and the sign-up's line.
    @ViewBuilder
    var menuColumn: some View {
        let methods = model.methods
        if !model.error.isEmpty {
            Label(model.error, systemImage: "exclamationmark.triangle.fill")
                .font(SharedStyle.Fonts.callout)
                .foregroundStyle(.red)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(SharedStyle.Space.x12)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.red.opacity(0.12)))
                .accessibilityAddTraits(.isStaticText)
        }
        if methods.contains(.oauth) {
            providerRow
                .padding(.horizontal, SharedStyle.Space.x12)
                .padding(.vertical, SharedStyle.Space.x8)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color(.secondarySystemBackground))
                )
            VStack(spacing: SharedStyle.Space.x8) {
                SignInField(suffix: addressSuffix) {
                    addressField
                }
                if model.withPassword {
                    SignInField {
                        passwordField
                    }
                }
                addressNotes
                    .font(SharedStyle.Fonts.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            goButton
                .keyboardShortcut(.defaultAction)
            if !model.withPassword {
                VStack(spacing: SharedStyle.Space.x6) {
                    oauthHint
                        .font(SharedStyle.Fonts.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    usePasswordButton
                        .buttonStyle(.borderless)
                        .font(SharedStyle.Fonts.callout)
                }
            }
        }
        let others = model.otherWays
        if !others.isEmpty {
            if methods.contains(.oauth) {
                orDivider
            }
            ForEach(others, id: \.self) { way in
                Button {
                    open(way)
                } label: {
                    wayLabel(way)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .disabled(model.busy)
            }
        }
        if methods.contains(.register), !model.context.intro {
            ViewThatFits {
                HStack(spacing: SharedStyle.Space.x4) {
                    noAccount
                }
                VStack(spacing: SharedStyle.Space.x4) {
                    noAccount
                }
            }
            .font(SharedStyle.Fonts.callout)
            .padding(.top, SharedStyle.Space.x8)
        }
        if methods.allSatisfy({ $0 == .restore }) {
            Text(String(localized: "SignIn.noWays", defaultValue: "This build offers no way to add an account here."))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
    }

    /// "or" between two hairlines.
    var orDivider: some View {
        HStack(spacing: SharedStyle.Space.x12) {
            VStack { Divider() }
            Text(String(localized: "SignIn.or", defaultValue: "or"))
                .font(SharedStyle.Fonts.footnote)
                .foregroundStyle(.secondary)
            VStack { Divider() }
        }
        .padding(.vertical, SharedStyle.Space.x2)
    }

    @ViewBuilder
    var oauthColumn: some View {
        oauthStatus
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(SharedStyle.Space.x16)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color(.secondarySystemBackground))
            )
        if case .error = model.oauth.stage {
            oauthActions
        }
    }
}

// MARK: - The OAuth screen

private extension SignInScreen {
    /// From Continue until the account connected: what the provider's page
    /// is doing, and what is left when it failed (web's `#oauthScreen`).
    @ViewBuilder
    var oauthScreen: some View {
        SharedSection {
            oauthStatus
                .padding(.vertical, SharedStyle.Space.x4)
        }
        if case .error = model.oauth.stage {
            SharedSection {
                oauthActions
                    .controlSize(.large)
            }
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
        }
    }

    var oauthStatus: some View {
        let account = model.oauth.account?.rawValue ?? ""
        let server = model.oauth.account?.domain ?? model.provider
        return VStack(alignment: .leading, spacing: SharedStyle.Space.x12) {
            Text(account)
                .font(SharedStyle.Fonts.headline)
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
        .accessibilityElement(children: .combine)
    }

    /// After a failure: Try again, or the password.
    var oauthActions: some View {
        VStack(spacing: SharedStyle.Space.x12) {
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
    }

    func progress(_ text: String) -> some View {
        HStack(spacing: SharedStyle.Space.x12) {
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
                    .font(SharedStyle.Fonts.headline)
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Circle().fill(Color.accentColor))
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}
