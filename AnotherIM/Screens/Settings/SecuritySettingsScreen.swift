import LocalAuthentication
import SwiftfulRouting
import SwiftUI

/// The app lock (porting guide A6, TACKY-MIGRATION.md §8.2): the auto-lock
/// delay (`storage set_autolock`; the app runs the timer), *Lock now* (`storage lock`) and
/// a note on Face ID / Touch ID, which opens the store through the device
/// slot. The per-account OMEMO devices and certificates are on each account's
/// Security page (AccountSecurityScreen). Below
/// them, the certificates accepted app-wide (AccountCertificatesSection with
/// no account).
struct SecuritySettingsScreen: View {
    @Environment(\.router) private var router
    @EnvironmentObject private var env: AppEnvironment
    @State private var autolockSeconds = 0
    @State private var isLoaded = false
    @State private var errorMessage: String?

    /// `0` is off; the rest are the Qt client's choices.
    private static let autolockChoices = [0, 60, 300, 900]

    var body: some View {
        Form {
            autolockSection
            lockSection
            biometricsSection
            // The app's own accepted certificates (CERTPIN): the sign-in
            // broker's and the directory lookup's, each account's being on
            // its Security page.
            AccountCertificatesSection(env: env, account: nil)
        }
        .background(SharedStyle.Colors.Background.light)
        .sharedTopBar(
            title: String(localized: .settingsGeneralSecurity),
            subtitle: nil,
            leading: {
                SharedTopBarButton(
                    image: Image(systemName: "chevron.left"),
                    action: {
                        router.dismissScreen()
                    }
                )
            }
        )
        .task {
            await load()
        }
        .alert(
            String(localized: .globalError),
            isPresented: Binding(
                get: { errorMessage != nil },
                set: { if !$0 { errorMessage = nil } }
            )
        ) {
            Button(.globalOk, role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }
}

private extension SecuritySettingsScreen {
    var autolockSection: some View {
        Section {
            SharedListAttributedRow(
                leadingItem: {
                    SharedSettingsItemSystemIcon(iconName: "timer")
                },
                title: String(localized: "Security.autolock.title", defaultValue: "Lock again after"),
                trailingItem: {
                    Picker("", selection: autolockBinding) {
                        ForEach(Self.autolockChoices, id: \.self) { seconds in
                            Text(Self.label(forSeconds: seconds))
                                .tag(seconds)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .disabled(!isLoaded)
                }
            )
        } header: {
            Text(String(localized: "Security.autolock.header", defaultValue: "App lock"))
        } footer: {
            Text(String(
                localized: "Security.autolock.footer",
                defaultValue: "The PIN is asked again when you come back after this long in the background. The vault is also locked whenever you choose Lock now."
            ))
        }
    }

    var lockSection: some View {
        Section {
            SharedListAttributedRow(
                iconName: "lock.fill",
                title: String(localized: .settingsLock),
                role: .destructive,
                actionIconType: .none,
                action: {
                    Task {
                        await env.lock()
                    }
                }
            )
        }
    }

    var biometricsSection: some View {
        Section {
            SharedListAttributedRow(
                leadingItem: {
                    SharedSettingsItemSystemIcon(iconName: biometrySymbolName)
                },
                title: biometryTitle,
                trailingItem: {
                    Image(systemName: biometryAvailable ? "checkmark.circle.fill" : "xmark.circle")
                        .foregroundStyle(biometryAvailable ? SharedStyle.Colors.Status.green : SharedStyle.Colors.Text.sub)
                }
            )
        } footer: {
            Text(biometryAvailable
                ? String(
                    localized: "Security.biometrics.footer.available",
                    defaultValue: "The lock screen offers it beside the PIN. The vault opens with a key kept in this device's Secure Enclave-backed keychain; nothing leaves the device."
                )
                : String(
                    localized: "Security.biometrics.footer.unavailable",
                    defaultValue: "Not set up on this device, or not allowed for this app in System Settings. The PIN always works."
                ))
        }
    }

    var autolockBinding: Binding<Int> {
        Binding(
            get: { autolockSeconds },
            set: { seconds in
                let previous = autolockSeconds
                autolockSeconds = seconds
                Task {
                    if let error = await env.setAutolock(seconds: seconds) {
                        autolockSeconds = previous
                        errorMessage = error
                    }
                }
            }
        )
    }

    /// `storage lock_info` carries the timer in force.
    func load() async {
        defer { isLoaded = true }
        guard let api = try? env.api(), let info = try? await api.storageLockInfo() else { return }
        autolockSeconds = Self.autolockChoices.contains(info.autolockSeconds) ? info.autolockSeconds : 0
    }

    static func label(forSeconds seconds: Int) -> String {
        switch seconds {
        case 0: return String(localized: "Security.autolock.off", defaultValue: "Never")
        case 60: return String(localized: "Security.autolock.minute", defaultValue: "1 minute")
        case 300: return String(localized: "Security.autolock.fiveMinutes", defaultValue: "5 minutes")
        case 900: return String(localized: "Security.autolock.fifteenMinutes", defaultValue: "15 minutes")
        default: return "\(seconds) s"
        }
    }

    var biometryContext: LAContext {
        let context = LAContext()
        var error: NSError?
        _ = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error)
        return context
    }

    var biometryAvailable: Bool {
        var error: NSError?
        return LAContext().canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error)
    }

    var biometrySymbolName: String {
        switch biometryContext.biometryType {
        case .faceID: return "faceid"
        case .touchID: return "touchid"
        default: return "lock.open"
        }
    }

    var biometryTitle: String {
        switch biometryContext.biometryType {
        case .faceID: return String(localized: "Security.biometrics.faceID", defaultValue: "Face ID")
        case .touchID: return String(localized: "Security.biometrics.touchID", defaultValue: "Touch ID")
        default: return String(localized: "Security.biometrics.generic", defaultValue: "Biometric unlock")
        }
    }
}
