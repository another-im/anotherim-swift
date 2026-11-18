import SwiftfulRouting
import SwiftUI

/// The first thing on screen after the phone's lock was set up
/// (`DeviceLockScreen`), as anotherim-js's welcome has it
/// (`views/welcome.ts`), drawn the system's way: the logo, "another.im",
/// the slogan, *I have an account*, *Create an account*, a quiet *Restore a
/// backup*, and "Don't trust the words, read the code" under them. There is
/// no "Protect your data" step: the store is encrypted with the device's
/// keys before this, and the messages lock with the phone.
///
/// Each button opens a screen of the sign-in (`SignInScreen`, the sign-up,
/// the restore) whose Back comes here. Gone the moment an account connects:
/// the root screen moves on by itself.
///
/// An install whose accounts are all turned off comes here too: each is
/// turned back on from here, Settings is behind the gear, and the restore,
/// which wants an empty store, is not offered.
struct WelcomeScreen: View {
    @Environment(\.router) private var router
    @EnvironmentObject private var env: AppEnvironment

    let availability: AccountsAvailability

    @State private var enabling: BareJID?
    @ScaledMetric(relativeTo: .largeTitle) private var logoSize: CGFloat = 112

    var body: some View {
        GeometryReader { proxy in
            ScrollView {
                VStack(spacing: 0) {
                    Spacer(minLength: 24)
                    Image(.logo)
                        .resizable()
                        .scaledToFit()
                        .frame(width: min(logoSize, 160), height: min(logoSize, 160))
                        .accessibilityHidden(true)
                    Spacer(minLength: 24)

                    Text(verbatim: "another.im")
                        .font(SharedStyle.Fonts.largeTitle.bold())
                        .accessibilityAddTraits(.isHeader)
                    VStack(spacing: 0) {
                        Text(String(localized: "Welcome.slogan.first", defaultValue: "Nobody runs this network."))
                        Text(String(localized: "Welcome.slogan.second", defaultValue: "Everybody does."))
                    }
                    .font(SharedStyle.Fonts.body)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .accessibilityElement(children: .combine)
                    .padding(.top, SharedStyle.Space.x8)
                    .padding(.bottom, SharedStyle.Space.x24)

                    disabledAccounts
                    ways
                    footer
                }
                .frame(maxWidth: 440)
                .padding(.horizontal, SharedStyle.Space.x20)
                .frame(maxWidth: .infinity, minHeight: proxy.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .background(Color(.systemBackground).ignoresSafeArea())
        // Over the scroll view, which fills the screen: under it, the gear
        // never got a tap.
        .overlay(alignment: .topTrailing) {
            if availability == .allDisabled {
                Button {
                    router.showScreen(.push) { _ in
                        SettingsScreen(
                            viewModel: SettingsViewModel(appEnv: env),
                            presentation: .welcome
                        )
                    }
                } label: {
                    Image(systemName: "gear")
                        .font(SharedStyle.Fonts.title2)
                        .padding(SharedStyle.Space.x12)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(String(localized: .settingsMainTitle))
                .padding()
            }
        }
        .toolbar(.hidden, for: .navigationBar)
    }

    /// *I have an account*, *Create an account*, and the quiet restore.
    private var ways: some View {
        VStack(spacing: SharedStyle.Space.x12) {
            Button {
                router.showScreen(.push) { _ in
                    SignInScreen(model: SignInModel(env: env, context: .welcome, backup: canRestore))
                }
            } label: {
                Text(String(localized: "Welcome.Btn.haveAccount", defaultValue: "I have an account"))
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)

            Button {
                router.showScreen(.push) { _ in
                    RegistrationScreen(
                        viewModel: RegistrationViewModel(appEnv: env),
                        signIn: SignInModel(env: env, context: .welcome, backup: canRestore)
                    )
                }
            } label: {
                Text(String(localized: "Welcome.Btn.register", defaultValue: "Create an account"))
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)

            if canRestore {
                Button(String(localized: "Welcome.Btn.restore", defaultValue: "Restore a backup")) {
                    router.showScreen(.push) { _ in
                        SignInRestoreScreen(env: env)
                    }
                }
                .buttonStyle(.borderless)
                .padding(.top, SharedStyle.Space.x4)
            }
        }
        .controlSize(.large)
        .fontWeight(.semibold)
    }

    private var footer: some View {
        VStack(spacing: SharedStyle.Space.x4) {
            if let source = URL(string: "https://another.im/#source") {
                Link(String(localized: "Welcome.source", defaultValue: "Don’t trust the words, read the code"), destination: source)
                    .foregroundStyle(.secondary)
                    .underline()
            }
            Text(verbatim: "another.im \(Self.version)")
                .foregroundStyle(.tertiary)
        }
        .font(SharedStyle.Fonts.footnote)
        .multilineTextAlignment(.center)
        .padding(.top, SharedStyle.Space.x20)
        .padding(.bottom, SharedStyle.Space.x12)
    }

    /// A restore wants a store with no accounts in it.
    private var canRestore: Bool {
        availability == .noAccounts
    }

    private static var version: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
    }

    /// The accounts this install has, all of them turned off: each one is
    /// turned back on from here. Signing in again is refused for an account
    /// already here, so this is the way back that needs no Settings.
    @ViewBuilder
    private var disabledAccounts: some View {
        if availability == .allDisabled {
            VStack(spacing: SharedStyle.Space.x12) {
                Text(.accountsDisabledTitle)
                    .font(SharedStyle.Fonts.headline)
                    .multilineTextAlignment(.center)
                Text(.accountsDisabledMessage)
                    .font(SharedStyle.Fonts.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                ForEach(env.accounts.filter { !$0.enabled }) { account in
                    Button {
                        enabling = account.bareJID
                        Task {
                            try? await env.setAccountEnabled(true, for: account.bareJID)
                            enabling = nil
                        }
                    } label: {
                        Text(String(localized: "Welcome.Btn.enableAccount", defaultValue: "Turn on \(account.bareJID.rawValue)"))
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .disabled(enabling != nil)
                }
            }
            .padding(.bottom, SharedStyle.Space.x24)
        }
    }
}
