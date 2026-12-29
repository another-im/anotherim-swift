import LocalAuthentication
import SwiftfulRouting
import SwiftUI

/// Security: the app lock (the auto-lock delay, `storage set_autolock`, and Lock now), what opens the messages here
/// (Face ID, Touch ID or the passcode, and what is true of the key when it is less than the Secure Enclave's), and
/// the certificates accepted app-wide. Each account's keys and certificates are on its own page.
struct SecuritySettingsScreen: View {
    @EnvironmentObject private var env: AppEnvironment
    @State private var autolockSeconds = 0
    @State private var isLoaded = false
    @State private var errorMessage: String?

    /// 0 is off
    private static let autolockChoices = [0, 60, 300, 900]

    var body: some View {
        KitForm {
            KitSection(title: String(localized: "Security.autolock.header", defaultValue: "App lock"), note: lockNote) {
                KitPickerRow(
                    title: String(localized: "Security.autolock.title", defaultValue: "Lock again after"),
                    value: Self.label(forSeconds: autolockSeconds),
                    selection: autolockBinding,
                    leading: { SettingsIcon.autolock.tile },
                    options: {
                        ForEach(Self.autolockChoices, id: \.self) { seconds in
                            Text(Self.label(forSeconds: seconds)).tag(seconds)
                        }
                    }
                )
                .disabled(!isLoaded)
                KitRow(title: biometryTitle, leading: { SettingsIcon.biometry(biometrySymbolName).tile }, trailing: {
                    Image(systemName: biometryAvailable ? "checkmark.circle.fill" : "xmark.circle")
                        .foregroundStyle(biometryAvailable ? SharedStyle.Colors.Status.green : SharedStyle.Colors.Text.sub)
                        .accessibilityLabel(biometryAvailable
                            ? String(localized: "Security.biometrics.on", defaultValue: "On")
                            : String(localized: "Security.biometrics.off", defaultValue: "Off"))
                })
                SettingsActionRow(icon: .lockNow, title: String(localized: .settingsLock), isDestructive: true) {
                    Task { await env.lock() }
                }
            }
            // the app's own accepted certificates: the sign-in broker's and the directory lookup's
            AccountCertificatesSection(env: env, account: nil)
        }
        .settingsPage(SettingsPage.security.title)
        .task { await load() }
        .alert(
            String(localized: .globalError),
            isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })
        ) {
            Button(.globalOk, role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }
}

private extension SecuritySettingsScreen {
    var lockNote: String {
        var lines = [biometryAvailable
            ? String(
                localized: "Security.biometrics.footer.device",
                defaultValue: "Opens your messages with Face ID, Touch ID or the iPhone passcode, by a Secure Enclave key"
            )
            : String(
                localized: "Security.biometrics.footer.passcode",
                defaultValue: "Face ID or Touch ID is not set up on this device, or not allowed for this app in System Settings: the iPhone passcode opens your messages"
            )]
        if let presenceNote { lines.append(presenceNote) }
        lines.append(String(localized: "Security.calls.footer", defaultValue: "Calls can still be answered from the lock screen"))
        return lines.joined(separator: "\n")
    }

    /// what is true of the key that opens the messages here, when it is less than the enclave's
    var presenceNote: String? {
        if !env.presence.isAvailable() {
            return String(
                localized: "Security.presence.footer.noPasscode.device",
                defaultValue: "This iPhone has no passcode, so your messages open without any check. Turn the passcode on to protect them"
            )
        }
        if !env.presence.isHardwareBacked() {
            return String(
                localized: "Security.presence.footer.software",
                defaultValue: "This device has no Secure Enclave: the key is not hardware-protected (simulator)"
            )
        }
        return nil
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

    /// `storage lock_info` carries the timer in force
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

    var biometryType: LABiometryType {
        let context = LAContext()
        var error: NSError?
        _ = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error)
        return context.biometryType
    }

    var biometryAvailable: Bool {
        var error: NSError?
        return LAContext().canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error)
    }

    var biometrySymbolName: String {
        switch biometryType {
        case .faceID: "faceid"
        case .touchID: "touchid"
        default: "lock.open"
        }
    }

    var biometryTitle: String {
        switch biometryType {
        case .faceID: String(localized: "Security.biometrics.faceID", defaultValue: "Face ID")
        case .touchID: String(localized: "Security.biometrics.touchID", defaultValue: "Touch ID")
        default: String(localized: "Security.biometrics.generic", defaultValue: "Biometric unlock")
        }
    }
}

/// The accepted certificates: per server, the pinned fingerprint or the end of an "ignore for 7 days", each removed
/// by a swipe or the row's menu after a question. With no account, the app's own list.
struct AccountCertificatesSection: View {
    @StateObject private var model: AccountCertificatesModel
    @EnvironmentObject private var env: AppEnvironment
    @State private var removing: String?

    init(env: AppEnvironment, account: BareJID?) {
        _model = StateObject(wrappedValue: AccountCertificatesModel(env: env, account: account))
    }

    var body: some View {
        KitSection(
            title: String(localized: "Certificates.section", defaultValue: "Certificates"),
            note: model.account == nil
                ? String(
                    localized: "Certificates.section.footer.app",
                    defaultValue: "Certificates you accepted although they could not be verified. Each account keeps its own on its Security page"
                )
                : String(localized: "Certificates.section.footer", defaultValue: "Certificates you accepted although they could not be verified")
        ) {
            if model.entries.isEmpty {
                SettingsQuietRow(text: String(localized: "Certificates.none", defaultValue: "None"))
            }
            ForEach(model.entries) { entry in
                VStack(alignment: .leading, spacing: SharedStyle.Space.x2) {
                    Text(entry.host)
                        .font(SharedStyle.Fonts.body)
                    Text(model.summary(entry))
                        .font(SharedStyle.Fonts.caption.monospaced())
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                        .textSelection(.enabled)
                }
                .swipeActions {
                    Button(String(localized: "Certificates.remove", defaultValue: "Remove"), role: .destructive) {
                        removing = entry.host
                    }
                }
                .kitHoldMenu {
                    [.item(KitMenuItem(id: "remove", title: String(localized: "Certificates.remove", defaultValue: "Remove"), systemImage: "trash", role: .destructive) {
                        removing = entry.host
                    })]
                }
            }
            if let error = model.error {
                KitFormError(text: error)
            }
        }
        .task { await model.reload() }
        // an answer to the prompt changes the list
        .onChange(of: env.pendingCertificate) { _, _ in
            Task { await model.reload() }
        }
        .confirmationDialog(
            removing.map(model.isListedTwice) == true
                ? String(localized: "Certificates.remove.title.both", defaultValue: "Stop trusting both certificates for this server?")
                : String(localized: "Certificates.remove.title", defaultValue: "Stop trusting this certificate?"),
            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
            titleVisibility: .visible
        ) {
            Button(String(localized: "Certificates.remove", defaultValue: "Remove"), role: .destructive) {
                if let host = removing {
                    Task { await model.remove(host: host) }
                }
                removing = nil
            }
        }
    }
}
