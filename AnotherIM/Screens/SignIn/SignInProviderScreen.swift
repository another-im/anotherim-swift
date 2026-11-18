import SwiftfulRouting
import SwiftUI

/// The provider for sign-in and sign-up, as anotherim-js's provider screen
/// has it (`views/signin-card.ts`, `#providerScreen`): another.im or any
/// server typed, and under Advanced settings the connection by hand -- a
/// host and port, STARTTLS or direct TLS, a WebSocket URL that outranks
/// them -- all optional. Opened by *Change* on the menu or the sign-up, and
/// back to it with *Use <server>*. Web's route chooser (Tor, I2P, a SOCKS5
/// proxy) is not here: the phone has no Tor or I2P to go through.
struct SignInProviderScreen: View {
    @Environment(\.router) private var router
    @ObservedObject var model: SignInModel
    @FocusState private var focus: Field?

    private enum Field: Hashable {
        case server
        case host
        case port
        case websocket
    }

    var body: some View {
        Form {
            SharedSection {
                Button {
                    model.otherServer = false
                    focus = nil
                } label: {
                    HStack(spacing: SharedStyle.Space.x12) {
                        ProviderMark(server: SignInMethods.defaultServer)
                        Text(verbatim: SignInMethods.defaultServer)
                            .font(SharedStyle.Fonts.headline)
                        Spacer()
                        checkmark(!model.otherServer)
                    }
                    .contentShape(Rectangle())
                }
                .foregroundStyle(.primary)
                .accessibilityAddTraits(model.otherServer ? [] : .isSelected)

                HStack(spacing: SharedStyle.Space.x12) {
                    ProviderMark(server: model.serverText.trimmingCharacters(in: .whitespaces))
                    VStack(alignment: .leading, spacing: SharedStyle.Space.x2) {
                        Text(String(localized: "SignIn.provider.custom", defaultValue: "Custom server"))
                            .font(SharedStyle.Fonts.headline)
                        TextField(
                            String(localized: "SignIn.provider.customPlaceholder", defaultValue: "Enter server address here…"),
                            text: $model.serverText
                        )
                        .textContentType(.URL)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .focused($focus, equals: .server)
                        .submitLabel(.done)
                        .onSubmit(use)
                        .accessibilityLabel(String(localized: "SignIn.provider.custom", defaultValue: "Custom server"))
                    }
                    Spacer()
                    checkmark(model.otherServer)
                }
                .contentShape(Rectangle())
                .onTapGesture {
                    model.otherServer = true
                    focus = .server
                }
                .accessibilityAddTraits(model.otherServer ? .isSelected : [])
            } header: {
                Text(String(localized: "SignIn.provider", defaultValue: "Provider"))
            } footer: {
                if model.nameNeeded {
                    Text(String(localized: "SignIn.provider.nameNeeded", defaultValue: "Type the server's name: the part of your address after @."))
                        .foregroundStyle(.red)
                } else if model.otherServer, !model.serverText.trimmingCharacters(in: .whitespaces).isEmpty, !model.providerValid {
                    Text(String(localized: "SignIn.provider.notAServer", defaultValue: "That is not a server name."))
                        .foregroundStyle(.red)
                }
            }
            .onChange(of: focus) { _, field in
                if field == .server {
                    model.otherServer = true
                }
            }

            SharedSection {
                DisclosureGroup(String(localized: "SignIn.provider.advanced", defaultValue: "Advanced settings"), isExpanded: $model.showsAdvanced) {
                    TextField(String(localized: "SignIn.provider.host", defaultValue: "Host"), text: $model.serverHost)
                        .textContentType(.URL)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .focused($focus, equals: .host)
                    TextField(model.directTLS ? "5223" : "5222", text: $model.serverPort)
                        .keyboardType(.numberPad)
                        .focused($focus, equals: .port)
                        .accessibilityLabel(String(localized: "SignIn.provider.port", defaultValue: "Port"))
                    Picker(String(localized: "SignIn.provider.encryption", defaultValue: "Encryption"), selection: $model.directTLS) {
                        Text(verbatim: "STARTTLS").tag(false)
                        Text(String(localized: "SignIn.provider.directTls", defaultValue: "Direct TLS")).tag(true)
                    }
                    .pickerStyle(.segmented)
                    TextField(String(localized: "SignIn.provider.websocket", defaultValue: "WebSocket URL"), text: $model.websocketURL)
                        .textContentType(.URL)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .focused($focus, equals: .websocket)
                }
            } footer: {
                if model.showsAdvanced {
                    if let problem = model.endpointProblem {
                        Text(problem)
                            .foregroundStyle(.red)
                    } else {
                        Text(String(
                            localized: "SignIn.provider.advancedHint",
                            defaultValue: "Optional. Leave empty to find the server from its name; the WebSocket URL outranks the host."
                        ))
                    }
                }
            }

            SharedSection {
                Button(action: use) {
                    Text(model.useProviderTitle)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(!model.providerValid || model.endpointProblem != nil)
                .accessibilityIdentifier("signIn.useProvider")
            }
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
        }
        .signInScreenChrome(String(localized: "SignIn.provider", defaultValue: "Provider"), backHidden: false)
        .scrollDismissesKeyboard(.interactively)
    }

    private func checkmark(_ on: Bool) -> some View {
        Image(systemName: "checkmark")
            .font(SharedStyle.Fonts.body.weight(.semibold))
            .foregroundStyle(Color.accentColor)
            .opacity(on ? 1 : 0)
            .accessibilityHidden(true)
    }

    private func use() {
        guard model.providerValid, model.endpointProblem == nil else { return }
        focus = nil
        router.dismissScreen()
    }
}
