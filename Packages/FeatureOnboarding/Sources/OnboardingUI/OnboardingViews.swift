import AnotherComponents
import AnotherDesign
import AnotherModels
import AnotherModelsFixtures
import AuthenticationServices
import OnboardingCore
import SwiftUI

/// The first screen without an account (anotherim-js's welcome): the mark,
/// the slogan, "I have an account" and "Create an account".
public struct WelcomeView: View {
    @State private var signIn: SignInModel
    private let client: OnboardingClient

    public init(client: OnboardingClient) {
        _signIn = State(initialValue: SignInModel(client: client))
        self.client = client
    }

    public var body: some View {
        NavigationStack {
            VStack(spacing: Space.large) {
                Spacer()
                Image.logo.resizable().scaledToFit().frame(width: 112, height: 112).accessibilityHidden(true)
                Text(verbatim: "another.im").font(.largeTitle.bold())
                Text("Nobody runs this network.\nEverybody does.", bundle: .module)
                    .font(.title3).foregroundStyle(.secondary).multilineTextAlignment(.center)
                Spacer()
                VStack(spacing: Space.medium) {
                    NavigationLink { SignInView(model: signIn, client: client) } label: {
                        Text("I have an account", bundle: .module).frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("welcome.signIn")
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
        .tint(.accent)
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
                        Button { dismiss() } label: { Text("Close", bundle: .module) }
                    }
                }
        }
        .tint(.accent)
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
                        row("Sign in with a QR code", "qrcode.viewfinder")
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
        .primaryAction(enabled: model.canSignIn, busy: model.isBusy || model.oauth == .asking, id: "signIn.continue") {
            Task {
                if model.showsPassword { await model.signInWithPassword() } else { await model.beginOAuth() }
            }
        } label: {
            primaryTitle
        }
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

    private var primaryTitle: Text {
        if let state = model.liveState { return stateText(state) }
        if model.showsPassword { return Text("Sign in", bundle: .module) }
        switch model.oauth {
        case .asking: return Text("Asking \(model.targetServer) how to sign in…", bundle: .module)
        case .browser: return Text("Finish signing in on your provider's page in the browser, then come back here.", bundle: .module)
        case .finishing: return Text("Signing in…", bundle: .module)
        case .idle, .failed: return Text("Continue on \(model.targetServer)", bundle: .module)
        }
    }

    @ViewBuilder
    private var footer: some View {
        if let problem = model.addressProblem {
            switch problem {
            case .needsName(let server): Text("Add your name to the address: name@\(server).", bundle: .module).foregroundStyle(.negative)
            case .notAnAddress(let server): Text("That is not an address. It looks like name@\(server).", bundle: .module).foregroundStyle(.negative)
            }
        } else if let banner = model.banner {
            switch banner {
            case .auth: Text("The server did not accept the username or the password.", bundle: .module).foregroundStyle(.negative)
            case .connection: Text("The server could not be reached. Check the server name and your connection.", bundle: .module).foregroundStyle(.negative)
            case .other(let text): Text(verbatim: text).foregroundStyle(.negative)
            }
        } else if case .failed(let text) = model.oauth {
            Text(verbatim: text).foregroundStyle(.negative)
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

extension View {
    /// The screen's one main action, as the platform has it: a large
    /// prominent button across the foot on a phone; on the Mac at the
    /// bottom right, Return pressing it, as a dialog's default button.
    func primaryAction<Title: View>(enabled: Bool, busy: Bool, id: String, action: @escaping () -> Void, @ViewBuilder label: () -> Title) -> some View {
        let title = label()
        return safeAreaInset(edge: .bottom) {
            Button(action: action) {
                HStack(spacing: Space.small) {
                    if busy { ProgressView().controlSize(.small) }
                    title
                }
                #if os(iOS)
                .frame(maxWidth: .infinity)
                #endif
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .keyboardShortcut(.defaultAction)
            .disabled(!enabled)
            .accessibilityIdentifier(id)
            .padding(Space.large)
            #if os(iOS)
            .frame(maxWidth: 560)
            #else
            .frame(maxWidth: .infinity, alignment: .trailing)
            #endif
            .background(.bar)
        }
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
                }
            }
            Section {
                DisclosureGroup {
                    TextField(text: $draft.host, prompt: Text("Host", bundle: .module)) { Text("Host", bundle: .module) }
                        .autocorrectionDisabled()
                    TextField(text: $port, prompt: Text(verbatim: draft.directTLS ? "5223" : "5222")) { Text("Port", bundle: .module) }
                        #if os(iOS)
                        .keyboardType(.numberPad)
                        #endif
                    Picker(selection: $draft.directTLS) {
                        Text(verbatim: "STARTTLS").tag(false)
                        Text(verbatim: "Direct TLS").tag(true)
                    } label: {
                        Text("Encryption", bundle: .module)
                    }
                    .pickerStyle(.segmented)
                    TextField(text: $draft.websocketURL, prompt: Text(verbatim: "wss://")) { Text("WebSocket URL", bundle: .module) }
                        .autocorrectionDisabled()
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
                Button {
                    var picked = draft
                    picked.domain = chosen
                    picked.port = Int(port).flatMap { (1...65535).contains($0) ? $0 : nil }
                    server = picked
                    dismiss()
                } label: {
                    valid ? Text("Use \(chosen)", bundle: .module) : Text("Use this provider", bundle: .module)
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
                Button { Task { problem = await model.signIn(link: link) } } label: { Text("Use", bundle: .module) }
                    .disabled(link.trimmingCharacters(in: .whitespaces).isEmpty || model.isBusy)
            } header: {
                Text("On a device where you are signed in, open the account and choose Link a device. Then scan the code it shows, or paste its link.", bundle: .module)
                    .textCase(nil)
            } footer: {
                if let problem { Text(verbatim: problem).foregroundStyle(.negative) }
            }
        }
        .formStyle(.grouped)
        .navigationTitle(Text("Sign in with a QR code", bundle: .module))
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
        .primaryAction(enabled: model.state == .ready && !signIn.isBusy, busy: model.state == .submitting || signIn.isBusy, id: "register.create") {
            Task { await model.submit() }
        } label: {
            if let state = signIn.liveState {
                stateText(state)
            } else if model.state == .submitting, model.usesProofOfWork {
                Text("Your device is solving the server's proof of work…", bundle: .module)
            } else if model.state == .submitting {
                Text("Creating…", bundle: .module)
            } else {
                Text("Create account", bundle: .module)
            }
        }
        .task(id: model.server) { await model.ask() }
        .onDisappear { Task { await model.cancel() } }
        .onChange(of: model.state) { _, state in
            guard state == .registered, let created = model.created else { return }
            Task { await signIn.signIn(jid: created.jid, password: created.password, server: model.server) }
        }
    }

    @ViewBuilder
    private var problemText: some View {
        switch model.problem {
        case .missing(let labels): Text("Still to answer: \(labels.joined(separator: ", ")).", bundle: .module).foregroundStyle(.negative)
        case .mismatch: Text("The passwords do not match.", bundle: .module).foregroundStyle(.negative)
        case .noUsername: Text("The account was created, but the server never asked for a username, so it could not be added here.", bundle: .module).foregroundStyle(.negative)

        case nil:
            switch signIn.banner {
            case .auth: Text("The server did not accept the username or the password.", bundle: .module).foregroundStyle(.negative)
            case .connection: Text("The server could not be reached. Check the server name and your connection.", bundle: .module).foregroundStyle(.negative)
            case .other(let text): Text(verbatim: text).foregroundStyle(.negative)
            case nil: EmptyView()
            }
        }
    }
}

#Preview("Welcome") {
    WelcomeView(client: .fixture())
}

#Preview("Add an account, dark") {
    AddAccountView(client: .fixture())
        .preferredColorScheme(.dark)
}
