import SwiftUI

/// "Sign in via SSO": the welcome card's organisation button
/// (docs/ONE-CLIENT.md §3.1). Shows the broker this build suggests with a
/// folded "Use a custom broker address" field, starts `SsoLogin` on Continue
/// and presents the broker's page (`SsoWebSheet`); after the account is
/// stored, the profile sheet follows once per account (D6), then the flow
/// closes -- the environment's root state has moved to main by itself.
struct SsoSignInSheet: View {
    @StateObject private var login: SsoLogin
    @Environment(\.dismiss) private var dismiss

    private let env: AppEnvironment
    private let onCompleted: ((BareJID) -> Void)?

    @State private var showsCustomBroker = false
    @State private var customBroker = ""
    @State private var profileTarget: SsoSignedIn?
    @State private var finished = false
    @FocusState private var focus: Field?

    private enum Field: Hashable {
        case broker
    }

    init(env: AppEnvironment, onCompleted: ((BareJID) -> Void)? = nil) {
        _login = StateObject(wrappedValue: SsoLogin(env: env))
        self.env = env
        self.onCompleted = onCompleted
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .center, spacing: 32) {
                Image(.logo)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 96, height: 96)

                VStack(spacing: SharedStyle.Spacing.default) {
                    Text(String(localized: "Sso.title", defaultValue: "Sign in via SSO"))
                        .font(SharedStyle.Fonts.head2semibold)
                        .foregroundStyle(SharedStyle.Colors.Text.main)
                    Text(String(
                        localized: "Sso.subtitle",
                        defaultValue: "Your organisation's sign-in page opens here. It identifies you and hands the app an account; nothing is typed into this app."
                    ))
                    .font(SharedStyle.Fonts.body2)
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                }

                brokerCard

                VStack(spacing: SharedStyle.Spacing.default) {
                    if let error = login.error {
                        Text(error)
                            .font(SharedStyle.Fonts.body3)
                            .foregroundStyle(SharedStyle.Colors.Status.red)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    Button {
                        focus = nil
                        applyCustomBrokerIfNeeded()
                        login.start()
                    } label: {
                        if login.busy {
                            ProgressView()
                                .tint(SharedStyle.Colors.Text.primaryButton)
                        } else {
                            Text(String(localized: "Sso.continue", defaultValue: "Continue"))
                        }
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(login.busy || !customBrokerAllowed)

                    if login.stage == .exchanging {
                        Text(String(localized: "Sso.exchanging", defaultValue: "Finishing the sign-in…"))
                            .font(SharedStyle.Fonts.body3)
                            .foregroundStyle(SharedStyle.Colors.Text.sub)
                    }
                }
            }
            .padding(.horizontal, SharedStyle.Padding.default)
            .padding(.top, SharedStyle.Padding.default)
            .padding(.bottom, 32)
        }
        .scrollDismissesKeyboard(.interactively)
        .sharedTopBar(
            title: nil,
            background: .clear,
            leading: {
                SharedTopBarButton(
                    image: Image(systemName: "xmark"),
                    action: {
                        login.cancel()
                        dismiss()
                    }
                )
            }
        )
        .background(
            SharedStyle.Colors.Background.light
                .ignoresSafeArea()
        )
        .task {
            await login.refresh()
        }
        .onDisappear {
            login.cancel()
        }
        .sheet(isPresented: webSheetBinding) {
            SsoWebSheet(login: login)
        }
        .sheet(item: $profileTarget, onDismiss: finish) { target in
            ProfileSetupSheet(env: env, account: target.account, profile: target.profile)
        }
        .onChange(of: login.signedIn) { _, signedIn in
            guard let signedIn else { return }
            Task {
                await offerProfile(signedIn)
            }
        }
    }

    // MARK: The broker

    private var brokerCard: some View {
        VStack(alignment: .leading, spacing: SharedStyle.Spacing.default) {
            HStack(spacing: SharedStyle.Spacing.halfBig) {
                Image(systemName: "building.2")
                    .font(SharedStyle.Fonts.icon)
                    .foregroundStyle(SharedStyle.Colors.Elements.active)
                VStack(alignment: .leading, spacing: 2) {
                    Text(String(localized: "Sso.broker.label", defaultValue: "Sign-in service"))
                        .font(SharedStyle.Fonts.body3)
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                    Text(URL(string: login.brokerUrl)?.host ?? login.brokerUrl)
                        .font(SharedStyle.Fonts.body2semibold)
                        .foregroundStyle(SharedStyle.Colors.Text.main)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer()
            }

            DisclosureGroup(isExpanded: $showsCustomBroker) {
                VStack(alignment: .leading, spacing: SharedStyle.Spacing.halfBig) {
                    UniversalInputCollection.TextField(
                        prompt: login.defaultBrokerUrl,
                        text: $customBroker,
                        focus: $focus,
                        fieldType: .broker,
                        contentType: .URL,
                        keyboardType: .URL,
                        submitLabel: .done,
                        action: {
                            focus = nil
                            applyCustomBrokerIfNeeded()
                        }
                    )
                    .padding(.top, SharedStyle.Spacing.halfBig)

                    Text(String(
                        localized: "Sso.broker.custom.hint",
                        defaultValue: "An https:// address your organisation gave you. Leave it empty to use the default."
                    ))
                    .font(SharedStyle.Fonts.body4)
                    .foregroundStyle(customBrokerAllowed ? SharedStyle.Colors.Text.sub : SharedStyle.Colors.Status.red)
                    .fixedSize(horizontal: false, vertical: true)
                }
            } label: {
                Text(String(localized: "Sso.broker.custom", defaultValue: "Use a custom broker address"))
                    .font(SharedStyle.Fonts.body3)
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
            }
            .tint(SharedStyle.Colors.Elements.active)
        }
        .padding(SharedStyle.Padding.default)
        .background {
            RoundedRectangle(cornerRadius: SharedStyle.CornerRadius.default)
                .fill(SharedStyle.Colors.Shape.white)
                .stroke(SharedStyle.Colors.Shape.lightBorder, lineWidth: 1)
        }
        .onChange(of: login.brokerUrl, initial: true) { _, broker in
            // What the setting holds is what the field shows, unless it is
            // the default (then the field stays empty and folded).
            if broker != login.defaultBrokerUrl, customBroker.isEmpty {
                customBroker = broker
                showsCustomBroker = true
            }
        }
    }

    private var customBrokerAllowed: Bool {
        let value = SsoLogin.normalised(customBroker)
        return value.isEmpty || SsoLogin.isAllowedBroker(value)
    }

    /// The field wins over the setting the moment the sign-in starts, as the
    /// Qt welcome screen writes it before the page opens.
    private func applyCustomBrokerIfNeeded() {
        let value = SsoLogin.normalised(customBroker)
        let current = login.brokerUrl == login.defaultBrokerUrl ? "" : login.brokerUrl
        if value != current {
            login.setBrokerUrl(value)
        }
    }

    private var webSheetBinding: Binding<Bool> {
        Binding(
            get: { login.stage == .browser && login.authorizeURL != nil },
            set: { presented in
                if !presented, login.stage == .browser {
                    login.cancel()
                }
            }
        )
    }

    // MARK: After the sign-in

    private func offerProfile(_ signedIn: SsoSignedIn) async {
        if await ProfileSetupSheet.isDue(env: env, account: signedIn.account) {
            profileTarget = signedIn
        } else {
            finish()
        }
    }

    private func finish() {
        guard !finished, let signedIn = login.signedIn else { return }
        finished = true
        onCompleted?(signedIn.account)
        dismiss()
    }
}

extension SsoSignedIn: Identifiable {
    var id: String {
        account.rawValue
    }
}
