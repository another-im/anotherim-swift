import SwiftfulRouting
import SwiftUI

/// The provider for the sign-in and the sign-up (web's `#providerScreen`): another.im or a server typed, and under
/// Advanced settings the connection by hand (host and port, STARTTLS or direct TLS, a WebSocket URL that outranks
/// them), all optional. Back with "Use <server>". Web's route chooser (Tor, I2P, SOCKS5) is not here.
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
        KitForm {
            Section {
                defaultRow
                customRow
            } header: {
                KitSectionTitle(text: String(localized: "SignIn.provider", defaultValue: "Provider"))
            } footer: {
                if let problem = serverProblem {
                    KitSectionNote(text: problem, isProblem: true)
                }
            }
            .onChange(of: focus) { _, field in
                if field == .server {
                    model.otherServer = true
                }
            }
            advancedSection
            Section {
                Button(action: use) {
                    Text(model.useProviderTitle)
                }
                .buttonStyle(.kitPrimary)
                .disabled(!model.providerValid || model.endpointProblem != nil)
                .keyboardShortcut(.defaultAction)
                .accessibilityIdentifier("signIn.useProvider")
                .signInButtonRow()
            }
        }
        .signInScreenChrome(String(localized: "SignIn.provider", defaultValue: "Provider"), backHidden: false)
    }

    private var defaultRow: some View {
        Button {
            model.otherServer = false
            focus = nil
        } label: {
            HStack(spacing: SharedStyle.Space.x12) {
                ProviderMark(server: SignInMethods.defaultServer)
                Text(verbatim: SignInMethods.defaultServer)
                    .font(SharedStyle.Fonts.body)
                    .foregroundStyle(SharedStyle.Colors.Text.main)
                    .frame(maxWidth: .infinity, alignment: .leading)
                checkmark(!model.otherServer)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(model.otherServer ? [] : .isSelected)
    }

    private var customRow: some View {
        HStack(spacing: SharedStyle.Space.x12) {
            ProviderMark(server: model.serverText.trimmingCharacters(in: .whitespaces))
            VStack(alignment: .leading, spacing: SharedStyle.Space.x2) {
                Text(String(localized: "SignIn.provider.custom", defaultValue: "Custom server"))
                    .font(SharedStyle.Fonts.subheadline)
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
                TextField(String(localized: "SignIn.provider.customPlaceholder", defaultValue: "Enter server address here…"), text: $model.serverText)
                    .font(SharedStyle.Fonts.body)
                    .textContentType(.URL)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .focused($focus, equals: .server)
                    .submitLabel(.done)
                    .onSubmit(use)
                    .accessibilityLabel(String(localized: "SignIn.provider.custom", defaultValue: "Custom server"))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            checkmark(model.otherServer)
        }
        .contentShape(Rectangle())
        .onTapGesture {
            model.otherServer = true
            focus = .server
        }
        .accessibilityAddTraits(model.otherServer ? .isSelected : [])
    }

    /// what is wrong with the server, red under the section
    private var serverProblem: String? {
        if model.nameNeeded {
            return String(localized: "SignIn.provider.nameNeeded", defaultValue: "Type the server's name: the part of your address after @.")
        }
        if model.otherServer, !model.serverText.trimmingCharacters(in: .whitespaces).isEmpty, !model.providerValid {
            return String(localized: "SignIn.provider.notAServer", defaultValue: "That is not a server name.")
        }
        return nil
    }

    private var advancedSection: some View {
        Section {
            DisclosureGroup(isExpanded: $model.showsAdvanced) {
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
            } label: {
                KitRow(String(localized: "SignIn.provider.advanced", defaultValue: "Advanced settings"), systemImage: "network", tint: Color(.systemTeal))
            }
            .font(SharedStyle.Fonts.body)
            .tint(SharedStyle.Colors.Elements.active)
        } footer: {
            if model.showsAdvanced {
                if let problem = model.endpointProblem {
                    KitSectionNote(text: problem, isProblem: true)
                } else {
                    KitSectionNote(text: String(
                        localized: "SignIn.provider.advancedHint",
                        defaultValue: "Optional. Leave empty to find the server from its name; the WebSocket URL outranks the host."
                    ))
                }
            }
        }
    }

    private func checkmark(_ on: Bool) -> some View {
        Image(systemName: "checkmark")
            .font(SharedStyle.Fonts.body.weight(.semibold))
            .foregroundStyle(SharedStyle.Colors.Elements.active)
            .opacity(on ? 1 : 0)
            .accessibilityHidden(true)
    }

    private func use() {
        guard model.providerValid, model.endpointProblem == nil else { return }
        focus = nil
        router.dismissScreen()
    }
}
