import AnotherComponents
import AnotherDesign
import AnotherModels
import AnotherModelsFixtures
import AuthenticationServices
import OnboardingCore
import SwiftUI

/// The first screen without an account (anotherim-js's welcome): the mark,
/// the slogan, "I have an account" and "Create an account"; when every
/// account on this device is turned off, a way to turn each one on again.
public struct WelcomeView: View {
    @State private var signIn: SignInModel
    @State private var welcome: WelcomeModel
    private let client: OnboardingClient

    public init(client: OnboardingClient) {
        _signIn = State(initialValue: SignInModel(client: client))
        _welcome = State(initialValue: WelcomeModel(client: client))
        self.client = client
    }

    public var body: some View {
        NavigationStack {
            // Scrolls once large text no longer fits; centred while it does.
            GeometryReader { proxy in
                ScrollView {
                    content.frame(minHeight: proxy.size.height)
                }
                .scrollBounceBehavior(.basedOnSize)
            }
            .background { WallpaperBackground(.pattern).ignoresSafeArea() }
            #if os(iOS)
            .toolbar(.hidden, for: .navigationBar)
            #endif
        }
        .accentTint()
        .task { await welcome.load() }
        .announcing(welcome.problem)
    }

    private var content: some View {
        VStack(spacing: Space.large) {
            Spacer()
            Image.logo.resizable().scaledToFit().frame(width: 112, height: 112).accessibilityHidden(true)
            Text(verbatim: "another.im").font(.largeTitle.bold())
            if welcome.disabled.isEmpty {
                Text("Nobody runs this network.\nEverybody does.", bundle: .module)
                    .font(.title3).foregroundStyle(.secondary).multilineTextAlignment(.center)
            } else {
                Text("Every account on this device is turned off. Turn one on to see its chats again, or sign in to another account.", bundle: .module)
                    .foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            Spacer()
            VStack(spacing: Space.medium) {
                ForEach(welcome.disabled) { account in
                    Button { Task { await welcome.turnOn(account.jid) } } label: {
                        HStack(spacing: Space.small) {
                            if welcome.enabling == account.jid { ProgressView().controlSize(.small) }
                            Text("Turn On \(account.jid)", bundle: .module).lineLimit(1).truncationMode(.middle)
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .prominentButton()
                    .disabled(welcome.enabling != nil)
                }
                if let problem = welcome.problem {
                    Text(verbatim: problem).font(.footnote).foregroundStyle(.negative).multilineTextAlignment(.center)
                }
                // Second to the accounts to turn on, when there are any.
                if welcome.disabled.isEmpty {
                    signInLink.prominentButton()
                } else {
                    signInLink.buttonStyle(.bordered)
                }
                NavigationLink { RegisterView(model: RegistrationModel(client: client), signIn: signIn) } label: {
                    Text("Create an account", bundle: .module).frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("welcome.register")
            }
            .controlSize(.large)
            .frame(maxWidth: 360)
            VStack(spacing: Space.tight) {
                if let url = URL(string: "https://another.im/#source") {
                    Link(destination: url) { Text("Don't trust the words, read the code", bundle: .module) }
                }
                Text(verbatim: client.version()).foregroundStyle(.secondary)
            }
            .font(.footnote)
        }
        .padding(Space.large)
        .frame(maxWidth: .infinity)
    }

    private var signInLink: some View {
        NavigationLink { SignInView(model: signIn, client: client) } label: {
            Text("I have an account", bundle: .module).frame(maxWidth: .infinity)
        }
        .accessibilityIdentifier("welcome.signIn")
    }
}

/// "Add an account" from the settings: the same sign-in in a sheet, without
/// the QR code (anotherim-js shows that only before any account exists).
public struct AddAccountView: View {
    @State private var signIn: SignInModel
    private let client: OnboardingClient
    @Environment(\.dismiss) private var dismiss

    public init(client: OnboardingClient) {
        _signIn = State(initialValue: SignInModel(client: client))
        self.client = client
    }

    public var body: some View {
        NavigationStack {
            SignInView(model: signIn, client: client, adding: true)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        CloseButton(fallback: Text("Close", bundle: .module)) { dismiss() }
                    }
                }
        }
        .accentTint()
        .onChange(of: signIn.signedIn) { _, jid in if jid != nil { dismiss() } }
    }
}

// MARK: - Sign in

struct SignInView: View {
    @Bindable var model: SignInModel
    let client: OnboardingClient
    var adding = false
    @Environment(\.webAuthenticationSession) private var webAuthentication

    var body: some View {
        Form {
            ProviderRow(server: $model.server)
            Section {
                // The provider's suffix beside the field, not over it: the Mac's
                // form puts a field's text on the right, where an overlay sat on it.
                HStack(spacing: 0) {
                    TextField(text: $model.address, prompt: Text("Username", bundle: .module)) {
                        Text("Your address", bundle: .module)
                    }
                    .labelsHidden()
                    .multilineTextAlignment(.leading)
                    .textContentType(.username)
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .keyboardType(.emailAddress)
                    .textInputAutocapitalization(.never)
                    #endif
                    .accessibilityIdentifier("signIn.address")
                    if !model.address.contains("@") {
                        Text(verbatim: "@\(model.server.domain)").foregroundStyle(.secondary)
                    }
                }
                if model.showsPassword {
                    SecureField(text: $model.password, prompt: Text("Password", bundle: .module)) {
                        Text("Password", bundle: .module)
                    }
                    .textContentType(.password)
                    .onSubmit { Task { await model.signInWithPassword() } }
                    .accessibilityIdentifier("signIn.password")
                }
            } footer: {
                footer
            }
            if !model.showsPassword {
                Section {
                    Button { model.passwordMode = true } label: { Text("Use address and password", bundle: .module) }
                }
            }
            if !adding {
                Section {
                    NavigationLink { LinkSignInView(model: model) } label: {
                        row("Sign in from another device", "qrcode")
                    }
                }
            }
            Section {
                NavigationLink { RegisterView(model: RegistrationModel(client: client), signIn: model) } label: {
                    Text("Don't have a chat account? **Create an account**", bundle: .module)
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle(adding ? Text("Add an account", bundle: .module) : Text("Sign in", bundle: .module))
        .disabled(model.isBusy)
        .primaryAction(enabled: model.canSignIn, busy: model.isBusy || model.oauth == .asking, status: status, id: "signIn.continue") {
            Task {
                if model.showsPassword { await model.signInWithPassword() } else { await model.beginOAuth() }
            }
        } label: {
            model.showsPassword ? Text("Sign In", bundle: .module) : Text("Continue", bundle: .module)
        }
        .announcing(problem)
        .task(id: browserURL) {
            guard let url = browserURL else { return }
            do {
                let back = try await webAuthentication.authenticate(using: url, callbackURLScheme: SignInModel.redirectScheme)
                await model.finishOAuth(back)
            } catch {
                model.cancelOAuth()
            }
        }
    }

    private var browserURL: URL? {
        if case .browser(let url) = model.oauth { url } else { nil }
    }

    /// How the sign-in is going, over the button.
    private var status: Text? {
        if let state = model.liveState { return stateText(state) }
        switch model.oauth {
        case .asking: return Text("Asking \(model.targetServer) how to sign in…", bundle: .module)
        case .browser: return Text("Finish signing in on your provider's page in the browser, then come back here.", bundle: .module)
        case .finishing: return Text("Signing in…", bundle: .module)
        case .idle, .failed: return nil
        }
    }

    /// What went wrong, under the address.
    private var problem: String? {
        if let problem = model.addressProblem {
            switch problem {
            case .needsName(let server): return String(localized: "Add your name to the address: name@\(server).", bundle: .module)
            case .notAnAddress(let server): return String(localized: "That is not an address. It looks like name@\(server).", bundle: .module)
            }
        }
        if let banner = model.banner { return banner.message }
        if case .failed(let text) = model.oauth { return text }
        return nil
    }

    @ViewBuilder
    private var footer: some View {
        if let problem {
            Text(verbatim: problem).foregroundStyle(.negative)
        } else if model.showsPassword, !model.passwordMode {
            Text("\(model.targetServer) has no sign-in page of its own. Sign in with your password.", bundle: .module)
        } else if !model.showsPassword {
            Text("You type your password on your provider's own page, not here.", bundle: .module)
        }
    }
}

/// The connection's state word while signing in, as anotherim-js says it.
func stateText(_ state: String) -> Text {
    switch state {
    case "connected": Text("connected", bundle: .module)
    case "auth-error": Text("sign-in failed", bundle: .module)
    case "conn-error": Text("connection failed", bundle: .module)
    case "waiting": Text("reconnecting…", bundle: .module)
    case "offline": Text("no network", bundle: .module)
    case "connecting": Text("connecting…", bundle: .module)
    case "authenticating": Text("authenticating…", bundle: .module)
    case "binding": Text("binding…", bundle: .module)
    default: Text("offline", bundle: .module)
    }
}

extension SignInModel.Banner {
    /// The banner's words.
    var message: String {
        switch self {
        case .auth: String(localized: "The server did not accept the username or the password.", bundle: .module)
        case .connection: String(localized: "The server could not be reached. Check the server name and your connection.", bundle: .module)
        case .notResponding: String(localized: "The server is not responding. Try again later.", bundle: .module)
        case .exists(enabled: true): String(localized: "This account is already on this device. You will find it in Settings, under Accounts.", bundle: .module)
        case .exists(enabled: false): String(localized: "This account is already on this device, turned off. Turn it on in Settings, under Accounts, or on the first screen.", bundle: .module)
        case .other(let text): text
        }
    }
}

extension View {
    /// The screen's one main action, as the platform has it: a large
    /// prominent button across the foot on a phone; on the Mac at the
    /// bottom right, Return pressing it, as a dialog's default button.
    /// The button says a short verb; how the action is going, `status`
    /// says over it.
    func primaryAction<Title: View>(enabled: Bool, busy: Bool, status: Text? = nil, id: String, action: @escaping () -> Void, @ViewBuilder label: () -> Title) -> some View {
        modifier(PrimaryAction(enabled: enabled, busy: busy, status: status, id: id, action: action, title: label()))
    }

    /// Says a problem shown under a field to VoiceOver as it appears.
    func announcing(_ message: String?) -> some View {
        onChange(of: message) { _, message in
            if let message { AccessibilityNotification.Announcement(message).post() }
        }
    }
}

private struct PrimaryAction<Title: View>: ViewModifier {
    let enabled: Bool
    let busy: Bool
    let status: Text?
    let id: String
    let action: () -> Void
    let title: Title

    func body(content: Content) -> some View {
        if #available(iOS 26, macOS 26, *) {
            content.safeAreaBar(edge: .bottom) { bar.buttonStyle(.glassProminent).foregroundStyle(.onAccent) }
        } else {
            content.safeAreaInset(edge: .bottom) { bar.prominentButton().background(.bar) }
        }
    }

    /// Without its button style, which the platform's version chooses.
    private var bar: some View {
        VStack(spacing: Space.small) {
            if busy || status != nil {
                HStack(spacing: Space.small) {
                    if busy { ProgressView().controlSize(.small) }
                    status
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .accessibilityElement(children: .combine)
            }
            Button(action: action) {
                title
                    #if os(iOS)
                    .frame(maxWidth: .infinity)
                    #endif
            }
            .controlSize(.large)
            .keyboardShortcut(.defaultAction)
            .disabled(!enabled)
            .accessibilityIdentifier(id)
        }
        .padding(Space.large)
        #if os(iOS)
        .frame(maxWidth: 560)
        #else
        .frame(maxWidth: .infinity, alignment: .trailing)
        #endif
    }
}

func row(_ title: LocalizedStringKey, _ symbol: String) -> some View {
    Label { Text(title, bundle: .module) } icon: { Image(systemName: symbol) }
}

// MARK: - Provider

/// The provider and a "Change" to its screen.
struct ProviderRow: View {
    @Binding var server: ServerChoice

    var body: some View {
        Section {
            NavigationLink { ProviderView(server: $server) } label: {
                LabeledContent {
                    Text("Change", bundle: .module)
                } label: {
                    Text(verbatim: server.domain).bold()
                    Text("Provider", bundle: .module)
                }
            }
        }
    }
}

/// another.im or a server of one's own, and how to reach it.
struct ProviderView: View {
    @Binding var server: ServerChoice
    @State private var draft: ServerChoice
    @State private var other: Bool
    /// The custom server's name, apart from the provider's: empty until typed.
    @State private var custom: String
    @State private var port: String
    @Environment(\.dismiss) private var dismiss

    init(server: Binding<ServerChoice>) {
        _server = server
        let current = server.wrappedValue
        _draft = State(initialValue: current)
        _other = State(initialValue: current.domain != ServerChoice.default)
        _custom = State(initialValue: current.domain == ServerChoice.default ? "" : current.domain)
        _port = State(initialValue: current.port.map(String.init) ?? "")
    }

    private var chosen: String { other ? custom.trimmingCharacters(in: .whitespaces).lowercased() : ServerChoice.default }
    private var valid: Bool { !other || AddressTarget.isServer(chosen) }

    private func use() {
        var picked = draft
        picked.domain = chosen
        picked.port = Int(port).flatMap { (1...65535).contains($0) ? $0 : nil }
        server = picked
        dismiss()
    }

    var body: some View {
        Form {
            Section {
                Picker(selection: $other) {
                    Text(verbatim: ServerChoice.default).tag(false)
                    Text("Custom server", bundle: .module).tag(true)
                } label: {
                    Text("Provider", bundle: .module)
                }
                .pickerStyle(.inline)
                .labelsHidden()
                if other {
                    TextField(text: $custom, prompt: Text("Enter server address here…", bundle: .module)) {
                        Text("Custom server", bundle: .module)
                    }
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    #endif
                }
            } footer: {
                if other, !custom.isEmpty, !valid {
                    Text("That is not a server name.", bundle: .module).foregroundStyle(.negative)
                } else if other, custom.isEmpty, draft.hasAdvanced {
                    Text("Type the server's name: the part of your address after @.", bundle: .module).foregroundStyle(.negative)
                } else if valid, !chosen.isEmpty {
                    Text("Your address ends in @\(chosen).", bundle: .module)
                }
            }
            Section {
                DisclosureGroup {
                    TextField(text: $draft.host, prompt: Text("Host", bundle: .module)) { Text("Host", bundle: .module) }
                        .autocorrectionDisabled()
                        #if os(iOS)
                        .textContentType(.URL)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        #endif
                    TextField(text: $port, prompt: Text(verbatim: draft.directTLS ? "5223" : "5222")) { Text("Port", bundle: .module) }
                        #if os(iOS)
                        .keyboardType(.numberPad)
                        #endif
                        .labeled(Text("Port", bundle: .module))
                    Picker(selection: $draft.directTLS) {
                        Text(verbatim: "STARTTLS").tag(false)
                        Text(verbatim: "Direct TLS").tag(true)
                    } label: {
                        Text("Encryption", bundle: .module)
                    }
                    .pickerStyle(.segmented)
                    TextField(text: $draft.websocketURL, prompt: Text(verbatim: "wss://")) { Text("WebSocket URL", bundle: .module) }
                        .autocorrectionDisabled()
                        #if os(iOS)
                        .textContentType(.URL)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        #endif
                        .labeled(Text("WebSocket URL", bundle: .module))
                } label: {
                    Text("Advanced settings", bundle: .module)
                }
            } footer: {
                Text("Optional. Leave empty to find the server from its name; the WebSocket URL outranks the host.", bundle: .module)
            }
        }
        .formStyle(.grouped)
        .navigationTitle(Text("Provider", bundle: .module))
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Group {
                    if #available(iOS 26, macOS 26, *) {
                        Button(role: .confirm, action: use)
                    } else {
                        Button(action: use) { Text("Done", bundle: .module) }
                    }
                }
                .disabled(!valid)
            }
        }
    }
}

// MARK: - Device link

/// Sign in with the code another device of the account shows: its link, pasted.
struct LinkSignInView: View {
    let model: SignInModel
    @State private var link = ""
    @State private var problem: String?

    var body: some View {
        Form {
            Section {
                TextField(text: $link, prompt: Text(verbatim: "xmpp:…")) { Text("Or paste the link", bundle: .module) }
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    #endif
                    .labeled(Text("Link", bundle: .module))
                ScanCodeButton { scanned in
                    link = scanned
                    Task { problem = await model.signIn(link: scanned) }
                }
                Button { Task { problem = await model.signIn(link: link) } } label: { Text("Use", bundle: .module) }
                    .disabled(link.trimmingCharacters(in: .whitespaces).isEmpty || model.isBusy)
            } header: {
                Text("On a device where you are signed in, open the account and choose Link a device. Scan the code it shows, or copy its link and paste it here.", bundle: .module)
                    .textCase(nil)
            } footer: {
                if let message { Text(verbatim: message).foregroundStyle(.negative) }
            }
        }
        .formStyle(.grouped)
        .navigationTitle(Text("Sign in from another device", bundle: .module))
        .announcing(message)
    }

    private var message: String? {
        problem ?? model.banner?.message
    }
}

// MARK: - Register

/// Create an account: the server's own form, asked as soon as the screen
/// opens or the provider changes; once created, it signs in.
struct RegisterView: View {
    @State var model: RegistrationModel
    let signIn: SignInModel

    var body: some View {
        @Bindable var model = model
        Form {
            ProviderRow(server: $model.server)
            Section {
                switch model.state {
                case .idle, .asking:
                    HStack { ProgressView(); Text("Asking \(model.server.domain) what it needs…", bundle: .module) }

                case .failed(let message):
                    Text(verbatim: message).foregroundStyle(.negative)
                    Button { Task { await model.retry() } } label: { Text("Try again", bundle: .module) }

                case .ready, .submitting, .registered:
                    if let instructions = model.form?.instructions, !instructions.isEmpty {
                        Text(verbatim: instructions).foregroundStyle(.secondary)
                    }
                    DataFormView(fields: model.fields, answers: $model.answers)
                }
            } footer: {
                if model.state == .idle || model.state == .asking {
                    Text("Not every server hands out accounts; the default one does.", bundle: .module)
                }
            }
            if model.form != nil {
                Section {
                    if model.usesProofOfWork {
                        Text("Your device proves you are not a robot with a short calculation when you create the account; there is nothing to read or type.", bundle: .module)
                    }
                    if model.offersBoth {
                        Button {
                            Task { await model.setChallenge(model.usesProofOfWork ? "captcha" : "pow") }
                        } label: {
                            model.usesProofOfWork ? Text("Read a picture instead", bundle: .module) : Text("Let the device prove it instead", bundle: .module)
                        }
                    }
                    Button { Task { await model.retry() } } label: { Text("Refresh form", bundle: .module) }
                } footer: {
                    problemText
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle(Text("Create an account", bundle: .module))
        .primaryAction(enabled: model.state == .ready && !signIn.isBusy, busy: model.state == .submitting || signIn.isBusy, status: status, id: "register.create") {
            Task { await model.submit() }
        } label: {
            Text("Create Account", bundle: .module)
        }
        .announcing(signIn.banner?.message)
        .task(id: model.server) { await model.ask() }
        .onDisappear { Task { await model.cancel() } }
        .onChange(of: model.state) { _, state in
            guard state == .registered, let created = model.created else { return }
            Task { await signIn.signIn(jid: created.jid, password: created.password, server: model.server) }
        }
    }

    private var status: Text? {
        if let state = signIn.liveState { return stateText(state) }
        guard model.state == .submitting else { return nil }
        return model.usesProofOfWork ? Text("Your device is solving the server's proof of work…", bundle: .module) : Text("Creating…", bundle: .module)
    }

    @ViewBuilder
    private var problemText: some View {
        switch model.problem {
        case .missing(let labels): Text("Still to answer: \(labels.joined(separator: ", ")).", bundle: .module).foregroundStyle(.negative)
        case .mismatch: Text("The passwords do not match.", bundle: .module).foregroundStyle(.negative)
        case .noUsername: Text("The account was created, but the server never asked for a username, so it could not be added here.", bundle: .module).foregroundStyle(.negative)

        case nil:
            if let banner = signIn.banner { Text(verbatim: banner.message).foregroundStyle(.negative) }
        }
    }
}

#Preview("Welcome") {
    WelcomeView(client: .fixture())
}

#Preview("Welcome, every account off") {
    var client = OnboardingClient.fixture()
    client.accounts = { [Account(jid: "testman001@another.im", name: "testman001", connection: .disabled)] }
    return WelcomeView(client: client)
}

#Preview("Add an account, dark") {
    AddAccountView(client: .fixture())
        .preferredColorScheme(.dark)
}
