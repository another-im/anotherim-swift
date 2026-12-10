import SwiftfulRouting
import SwiftUI

/// The first screen after the lock was set up (web's `views/welcome.ts`): the logo, "another.im", the slogan, then
/// I have an account (the accent), Create an account (its wash), a quiet Restore a backup, and "Don't trust the
/// words, read the code" with the version at the foot. Each opens a sign-in screen whose Back comes here; gone
/// once an account connects.
///
/// An install whose accounts are all off comes here too: each is turned back on from here, Settings is behind
/// the gear, and the restore, which wants an empty store, is not offered.
struct WelcomeScreen: View {
    @Environment(\.router) private var router
    @EnvironmentObject private var env: AppEnvironment

    let availability: AccountsAvailability

    @State private var enabling: BareJID?

    var body: some View {
        GeometryReader { proxy in
            ScrollView {
                VStack(spacing: 0) {
                    Spacer(minLength: SharedStyle.Space.x24)
                    WelcomeBrand()
                    Spacer(minLength: SharedStyle.Space.x32)
                    VStack(spacing: SharedStyle.Space.x24) {
                        disabledAccounts
                        ways
                    }
                    footer
                }
                .frame(maxWidth: SignInColumn.width)
                .padding(.horizontal, SharedStyle.Space.x20)
                .frame(maxWidth: .infinity, minHeight: proxy.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .background(Color(.systemBackground).ignoresSafeArea())
        .overlay(alignment: .topTrailing) {
            if availability == .allDisabled {
                KitBarButton(systemImage: "gearshape", label: String(localized: .settingsMainTitle)) {
                    router.showScreen(.push) { _ in
                        SettingsScreen(viewModel: SettingsViewModel(appEnv: env), presentation: .welcome)
                    }
                }
                .padding(SharedStyle.Space.x8)
            }
        }
        .toolbar(.hidden, for: .navigationBar)
    }

    private var ways: some View {
        VStack(spacing: SharedStyle.Space.x12) {
            Button(String(localized: "Welcome.Btn.haveAccount", defaultValue: "I have an account")) {
                router.showScreen(.push) { _ in
                    SignInScreen(model: SignInModel(env: env, context: .welcome, backup: canRestore))
                }
            }
            .buttonStyle(.kitPrimary)
            .accessibilityIdentifier("welcome.haveAccount")

            Button(String(localized: "Welcome.Btn.register", defaultValue: "Create an account")) {
                router.showScreen(.push) { _ in
                    RegistrationScreen(
                        viewModel: RegistrationViewModel(appEnv: env),
                        signIn: SignInModel(env: env, context: .welcome, backup: canRestore)
                    )
                }
            }
            .buttonStyle(.kitSecondary)

            if canRestore {
                Button(String(localized: "Welcome.Btn.restore", defaultValue: "Restore a backup")) {
                    router.showScreen(.push) { _ in
                        SignInRestoreScreen(env: env)
                    }
                }
                .buttonStyle(.borderless)
                .font(SharedStyle.Fonts.body.weight(.semibold))
                .tint(SharedStyle.Colors.Elements.active)
                .frame(minHeight: SharedStyle.Size.hitTarget)
            }
        }
    }

    private var footer: some View {
        VStack(spacing: SharedStyle.Space.x4) {
            if let source = URL(string: "https://another.im/#source") {
                Link(String(localized: "Welcome.source", defaultValue: "Don’t trust the words, read the code"), destination: source)
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
                    .underline()
            }
            Text(verbatim: "another.im \(Self.version)")
                .foregroundStyle(Color(.tertiaryLabel))
        }
        .font(SharedStyle.Fonts.footnote)
        .multilineTextAlignment(.center)
        .padding(.top, SharedStyle.Space.x24)
        .padding(.bottom, SharedStyle.Space.x12)
    }

    /// a restore wants a store with no accounts in it
    private var canRestore: Bool {
        availability == .noAccounts
    }

    private static var version: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
    }

    /// the accounts here, all off: each turned back on from here, as signing in again is refused for them
    @ViewBuilder
    private var disabledAccounts: some View {
        if availability == .allDisabled {
            VStack(spacing: SharedStyle.Space.x12) {
                VStack(spacing: SharedStyle.Space.x4) {
                    Text(.accountsDisabledTitle)
                        .font(SharedStyle.Fonts.headline)
                    Text(.accountsDisabledMessage)
                        .font(SharedStyle.Fonts.subheadline)
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                }
                .multilineTextAlignment(.center)
                ForEach(env.accounts.filter { !$0.enabled }) { account in
                    Button {
                        enabling = account.bareJID
                        Task {
                            try? await env.setAccountEnabled(true, for: account.bareJID)
                            enabling = nil
                        }
                    } label: {
                        SignInButtonLabel(
                            title: String(localized: "Welcome.Btn.enableAccount", defaultValue: "Turn on \(account.bareJID.rawValue)"),
                            isWorking: enabling == account.bareJID
                        )
                        .lineLimit(1)
                        .truncationMode(.middle)
                    }
                    .buttonStyle(.kitPrimary)
                    .disabled(enabling != nil)
                }
            }
        }
    }
}

/// The logo and the name, centred: the start screen's and the welcome's.
struct WelcomeBrand: View {
    var slogan = true

    var body: some View {
        VStack(spacing: SharedStyle.Space.x16) {
            let side = min(SharedStyle.scaled(SharedListRowIconSize.profile.size, relativeTo: .largeTitle), 160)
            Image(.logo)
                .resizable()
                .scaledToFit()
                .frame(width: side, height: side)
                .accessibilityHidden(true)
            VStack(spacing: SharedStyle.Space.x8) {
                Text(verbatim: "another.im")
                    .font(SharedStyle.Fonts.largeTitle.bold())
                    .foregroundStyle(SharedStyle.Colors.Text.main)
                    .accessibilityAddTraits(.isHeader)
                if slogan {
                    VStack(spacing: 0) {
                        Text(String(localized: "Welcome.slogan.first", defaultValue: "Nobody runs this network."))
                        Text(String(localized: "Welcome.slogan.second", defaultValue: "Everybody does."))
                    }
                    .font(SharedStyle.Fonts.body)
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
                    .multilineTextAlignment(.center)
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }
}

/// The brand alone while the backend boots and the store is read, as web's welcome draws its `boot` phase.
struct StartScreen: View {
    var body: some View {
        WelcomeBrand(slogan: false)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(.systemBackground).ignoresSafeArea())
    }
}
