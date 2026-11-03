import AnotherComponents
import AnotherDesign
import AnotherModels
import AnotherModelsFixtures
import SettingsCore
import SwiftUI
#if os(iOS)
import UIKit
#endif

/// The app-wide settings: a list of sections on a phone and an iPad, the
/// Settings window's tabs on the Mac. Everything is the system's own:
/// `Form`, `Toggle`, `Picker`, `LabeledContent`, `Link`, `ShareLink`.
public struct SettingsView: View {
    @State private var model: SettingsModel
    @State private var accounts: AccountsListModel
    private let accountsClient: AccountsClient
    private let onAddAccount: (() -> Void)?
    private let onClose: (() -> Void)?
    private let accountSecurity: ((String) -> AnyView)?
    private let appCertificates: AnyView?
    private let newPin: NewPin?

    /// `onAddAccount`: the app opens the sign-in (another feature's screen).
    /// `accountSecurity`: an account's keys and certificates, a page of its
    /// own; `appCertificates`: the app's accepted certificates, a section of
    /// Security (both the security feature's, from the app). `onClose`: the
    /// settings are a sheet (an iPad's), with a button that closes it.
    /// `newPin`: the lock feature's screen that makes a PIN, shown in a
    /// sheet, which calls its argument when the PIN is set.
    public init(
        settings: SettingsClient, accounts: AccountsClient, onAddAccount: (() -> Void)? = nil, onClose: (() -> Void)? = nil,
        accountSecurity: ((String) -> AnyView)? = nil, appCertificates: AnyView? = nil, newPin: NewPin? = nil
    ) {
        (self.onAddAccount, self.onClose, self.accountSecurity, self.appCertificates) = (onAddAccount, onClose, accountSecurity, appCertificates)
        self.newPin = newPin
        _model = State(initialValue: SettingsModel(client: settings))
        _accounts = State(initialValue: AccountsListModel(client: accounts))
        accountsClient = accounts
    }

    public var body: some View {
        content
            .accentTint()
            .task { await model.load() }
            .alert(Text("Not changed", bundle: .module), isPresented: Binding(
                get: { model.error != nil },
                set: { if !$0 { model.error = nil } }
            )) {
                Button(role: .cancel) {} label: { Text("OK", bundle: .module) }
            } message: {
                Text(verbatim: model.error ?? "")
            }
    }

    @ViewBuilder
    private var content: some View {
        #if os(macOS)
        TabView {
            NavigationStack {
                Form { AccountsSection(model: accounts, client: accountsClient, onAdd: onAddAccount, security: accountSecurity) }
                    .formStyle(.grouped)
            }
            .tabItem { row("Accounts", "at") }
            PrivacyForm(model: model).tabItem { row("Privacy", "hand.raised") }
            SecurityForm(model: model, certificates: appCertificates, newPin: newPin).tabItem { row("Security", "lock.shield") }
            AppearanceForm(model: model).tabItem { row("Appearance", "paintpalette") }
            DataForm(model: model).tabItem { row("Data and Storage", "arrow.down.circle") }
            AboutForm(model: model).tabItem { row("About", "info.circle") }
        }
        .formStyle(.grouped)
        // A fixed width, as a Settings window has; the height follows the tab.
        .frame(width: 560)
        .frame(minHeight: 420)
        #else
        NavigationStack {
            Form {
                AccountsSection(model: accounts, client: accountsClient, onAdd: onAddAccount, security: accountSecurity)
                Section {
                    NavigationLink { PrivacyForm(model: model) } label: { row("Privacy", "hand.raised") }
                        .accessibilityIdentifier("settings.privacy")
                    NavigationLink { SecurityForm(model: model, certificates: appCertificates, newPin: newPin) } label: { row("Security", "lock.shield") }
                        .accessibilityIdentifier("settings.security")
                }
                Section {
                    NavigationLink { AppearanceForm(model: model) } label: { row("Appearance", "paintpalette") }
                        .accessibilityIdentifier("settings.appearance")
                    NavigationLink { DataForm(model: model) } label: { row("Data and Storage", "arrow.down.circle") }
                        .accessibilityIdentifier("settings.data")
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        // The app's page in the system Settings: notifications, camera, microphone.
                        Link(destination: url) { row("App Permissions", "arrow.up.forward.app") }
                            .tint(.primary)
                            .accessibilityIdentifier("settings.system")
                    }
                }
                Section {
                    NavigationLink { AboutForm(model: model) } label: { row("About", "info.circle") }
                        .accessibilityIdentifier("settings.about")
                }
            }
            .navigationTitle(Text("Settings", bundle: .module))
            .toolbar {
                if let onClose {
                    ToolbarItem(placement: .confirmationAction) {
                        CloseButton(fallback: Text("Done", bundle: .module), action: onClose)
                    }
                }
            }
        }
        #endif
    }
}

/// A row's title and symbol.
func row(_ title: LocalizedStringKey, _ symbol: String) -> some View {
    Label {
        Text(title, bundle: .module)
    } icon: {
        Image(systemName: symbol)
    }
}

// MARK: - Sections

private struct PrivacyForm: View {
    @Bindable var model: SettingsModel

    var body: some View {
        Form {
            Section {
                Toggle(isOn: $model.privacy.deliveryReceipts) { Text("Delivery Receipts", bundle: .module) }
                Toggle(isOn: $model.privacy.typingStatus) { Text("Typing Status", bundle: .module) }
            } footer: {
                Text("Control whether others receive delivery and typing status information.", bundle: .module)
            }
            Section {
                Toggle(isOn: $model.privacy.messagesFromStrangers) { Text("Messages", bundle: .module) }
                Toggle(isOn: $model.privacy.callsFromStrangers) { Text("Calls", bundle: .module) }
            } header: {
                Text("From People Not in Your Contacts", bundle: .module)
            } footer: {
                Text("Decide if people outside your contacts can reach you.", bundle: .module)
            }
            Section {
                Picker(selection: $model.privacy.linkPreviews) {
                    Text("None", bundle: .module).tag(LinkPreviews.never)
                    Text("Others' Only", bundle: .module).tag(LinkPreviews.sender)
                    Text("Others' and Mine", bundle: .module).tag(LinkPreviews.always)
                } label: {
                    Text("Link Previews", bundle: .module)
                }
                .accessibilityIdentifier("settings.privacy.linkPreviews")
            } footer: {
                Text("A preview of your link is made by fetching its page from this device, as opening it would; the site sees your address.", bundle: .module)
            }
        }
        .navigationTitle(Text("Privacy", bundle: .module))
    }
}

/// The lock feature's new-PIN screen; its argument is called once the PIN is set.
public typealias NewPin = (_ done: @escaping () -> Void) -> AnyView

private struct SecurityForm: View {
    let model: SettingsModel
    let certificates: AnyView?
    let newPin: NewPin?
    @State private var makingPin = false

    var body: some View {
        Form {
            if let newPin {
                Section {
                    Toggle(isOn: Binding(
                        get: { model.pinEnabled ?? false },
                        set: { on in
                            if on { makingPin = true } else { Task { await model.turnPinOff() } }
                        }
                    )) {
                        Text("App PIN", bundle: .module)
                    }
                    .disabled(model.pinEnabled == nil)
                    .accessibilityIdentifier("settings.pin")
                    // On the row: a Section's modifiers go to its rows, and a sheet there never shows.
                    .sheet(isPresented: $makingPin) {
                        newPin {
                            makingPin = false
                            Task { await model.pinChanged() }
                        }
                    }
                    if model.pinEnabled == true {
                        Button { makingPin = true } label: { Text("Change PIN", bundle: .module) }
                            .accessibilityIdentifier("settings.pin.change")
                    }
                } footer: {
                    Text("Six digits asked for after Face ID, Touch ID or the passcode, as a second lock on your messages here.", bundle: .module)
                }
            }
            Section {
                Picker(selection: Binding(
                    get: { model.autolock ?? 0 },
                    set: { seconds in Task { await model.setAutolock(seconds) } }
                )) {
                    ForEach(SettingsModel.autolockChoices, id: \.self) { seconds in
                        delay(seconds).tag(seconds)
                    }
                } label: {
                    Text("Lock Again After", bundle: .module)
                }
                .disabled(model.autolock == nil)
            } footer: {
                Text("The app locks again when you come back after this long away. A call answered from the lock screen opens only what the call needs.", bundle: .module)
            }
            Section {
                Button {
                    Task { await model.lockNow() }
                } label: {
                    row("Lock Now", "lock.fill")
                }
                .accessibilityIdentifier("settings.lockNow")
            }
            Section {
                LabeledContent {
                    model.biometry == nil ? Text("Not Available", bundle: .module) : Text("On", bundle: .module)
                } label: {
                    biometryTitle
                }
            } footer: {
                VStack(alignment: .leading, spacing: Space.small) {
                    biometryNote
                    presenceNote
                }
            }
            if let certificates { certificates }
        }
        .navigationTitle(Text("Security", bundle: .module))
    }

    private func delay(_ seconds: Int) -> Text {
        switch seconds {
        case 0: Text("Never", bundle: .module)
        case 60: Text("1 minute", bundle: .module)
        case 300: Text("5 minutes", bundle: .module)
        default: Text("15 minutes", bundle: .module)
        }
    }

    private var biometryTitle: Text {
        switch model.biometry {
        case .faceID: Text("Face ID", bundle: .module)
        case .touchID: Text("Touch ID", bundle: .module)
        case .opticID: Text("Optic ID", bundle: .module)
        case nil: Text("Biometric Unlock", bundle: .module)
        }
    }

    private var biometryNote: Text {
        #if os(iOS)
        let unavailable = Text("Not set up on this device, or not allowed for this app in Settings. The passcode always works.", bundle: .module)
        #else
        let unavailable = Text("Not set up on this Mac, or not allowed for this app in System Settings. Your Mac's password always works.", bundle: .module)
        #endif
        return model.biometry == nil
            ? unavailable
            : Text("Your messages open only with you here: Face ID, Touch ID or the passcode. Calls can still be answered from the lock screen.", bundle: .module)
    }

    @ViewBuilder
    private var presenceNote: some View {
        switch model.presenceKey {
        case .hardware:
            EmptyView()

        case .software:
            Text("This device has no Secure Enclave, so the key that opens your messages is not hardware-protected here.", bundle: .module)

        case .noPasscode:
            Text("This device has no passcode, so it cannot ask for you: your messages open with this device's key, and the app's PIN if you turn it on. Turn the passcode on, and the next unlock gives them a key only you can open.", bundle: .module)
        }
    }
}

private struct AppearanceForm: View {
    @Bindable var model: SettingsModel
    /// Read by every chat (`Wallpaper.storageKey`).
    @AppStorage(Wallpaper.storageKey) private var wallpaper = Wallpaper.standard
    @AppStorage(AccentChoice.storageKey) private var accent = AccentChoice.indigo

    var body: some View {
        Form {
            Picker(selection: $model.appearance) {
                Text("System", bundle: .module).tag(Appearance.system)
                Text("Light", bundle: .module).tag(Appearance.light)
                Text("Dark", bundle: .module).tag(Appearance.dark)
            } label: {
                Text("Appearance", bundle: .module)
            }
            .pickerStyle(.inline)
            Section {
                HStack(spacing: Space.small) {
                    ForEach(AccentChoice.allCases, id: \.self) { choice in
                        Button { accent = choice } label: {
                            Circle().fill(choice.color).frame(width: 30, height: 30)
                                .overlay { if choice == accent { Image(systemName: "checkmark").font(.footnote.weight(.bold)).foregroundStyle(.white) } }
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text(verbatim: choice.rawValue.capitalized))
                        .accessibilityAddTraits(choice == accent ? .isSelected : [])
                    }
                }
                .accessibilityIdentifier("settings.accent")
            } header: {
                Text("Accent Color", bundle: .module)
            }
            Section {
                Picker(selection: $wallpaper) {
                    ForEach(Wallpaper.allCases, id: \.self) { choice in
                        Label {
                            switch choice {
                            case .pattern: Text("Pattern", bundle: .module)
                            case .gradient: Text("Gradient", bundle: .module)
                            case .plain: Text("Plain", bundle: .module)
                            }
                        } icon: {
                            WallpaperBackground(choice).frame(width: 28, height: 28).clipShape(.rect(cornerRadius: 6))
                        }
                        .tag(choice)
                    }
                } label: {
                    Text("Chat Wallpaper", bundle: .module)
                }
                .accessibilityIdentifier("settings.wallpaper")
                Toggle(isOn: $model.chatAutofocus) { Text("Keyboard When a Chat Opens", bundle: .module) }
            }
        }
        .navigationTitle(Text("Appearance", bundle: .module))
    }
}

private struct DataForm: View {
    @Bindable var model: SettingsModel

    var body: some View {
        Form {
            Section {
                Toggle(isOn: $model.attachments.automaticDownload) { Text("Auto-download", bundle: .module) }
                #if os(iOS)
                Toggle(isOn: $model.attachments.accessFromFiles) { Text("Access from Files", bundle: .module) }
                #endif
            }
            Section {
                limit(Text("Wi-Fi Downloads", bundle: .module), $model.attachments.wifiLimitMegabytes)
                limit(Text("Cellular Downloads", bundle: .module), $model.attachments.cellularLimitMegabytes)
            } header: {
                Text("File Size Limits", bundle: .module)
            }
            .disabled(!model.attachments.automaticDownload)
            Section {
                NavigationLink { BackupView(model: model) } label: { row("Back Up", "externaldrive.badge.timemachine") }
                    .accessibilityIdentifier("settings.backup")
            } footer: {
                Text("Every account, its keys and its history in one file, sealed under a passphrase.", bundle: .module)
            }
        }
        .navigationTitle(Text("Data and Storage", bundle: .module))
    }

    private func limit(_ title: Text, _ megabytes: Binding<Int>) -> some View {
        let range = AttachmentSettings.limits
        return VStack(alignment: .leading) {
            LabeledContent {
                Text(Measurement(value: Double(megabytes.wrappedValue), unit: UnitInformationStorage.megabytes), format: .measurement(width: .abbreviated))
                    .monospacedDigit()
            } label: {
                title
            }
            Slider(
                value: Binding(get: { Double(megabytes.wrappedValue) }, set: { megabytes.wrappedValue = Int($0.rounded()) }),
                in: Double(range.lowerBound)...Double(range.upperBound),
                step: 1
            ) {
                title
            }
            .labelsHidden()
            .accessibilityValue(Text(Measurement(value: Double(megabytes.wrappedValue), unit: UnitInformationStorage.megabytes), format: .measurement(width: .wide)))
        }
    }
}

/// The install as one XEP-0227 file (`.aimbak`), sealed under a passphrase
/// typed twice, the accounts' passwords in it when asked; then shared or saved.
private struct BackupView: View {
    let model: SettingsModel
    @State private var passphrase = ""
    @State private var again = ""
    @State private var passwords = false
    @State private var file: URL?
    @State private var problem: String?
    @State private var isWorking = false

    var body: some View {
        Form {
            Section {
                SecureField(text: $passphrase) { Text("Passphrase", bundle: .module) }
                SecureField(text: $again) { Text("Passphrase Again", bundle: .module) }
                Toggle(isOn: $passwords) { Text("Include Account Passwords", bundle: .module) }
            } footer: {
                Text("Without the passphrase the backup cannot be opened, by anyone.", bundle: .module)
            }
            Section {
                if let file {
                    ShareLink(item: file) { row("Save or Share the Backup", "square.and.arrow.up") }
                } else if isWorking {
                    HStack { ProgressView(); Text("Writing the backup…", bundle: .module) }
                } else {
                    Button(action: export) { Text("Make Backup", bundle: .module) }
                        .disabled(passphrase.count < 8 || passphrase != again)
                        .accessibilityIdentifier("settings.backup.make")
                }
            } footer: {
                if let problem {
                    Text(verbatim: problem).foregroundStyle(.negative)
                } else if !again.isEmpty, passphrase != again {
                    Text("The two do not match.", bundle: .module).foregroundStyle(.negative)
                } else if !passphrase.isEmpty, passphrase.count < 8 {
                    Text("At least 8 characters.", bundle: .module)
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle(Text("Back Up", bundle: .module))
        .onChange(of: passphrase) { file = nil }
        .onChange(of: passwords) { file = nil }
    }

    private func export() {
        isWorking = true
        problem = nil
        Task {
            defer { isWorking = false }
            do { file = try await model.exportBackup(passphrase: passphrase, passwords: passwords) } catch { problem = error.localizedDescription }
        }
    }
}

private struct AboutForm: View {
    let model: SettingsModel
    @State private var logs: URL?
    @State private var confirmingDelete = false
    /// Why the log could not be read or deleted.
    @State private var logError: String?

    var body: some View {
        Form {
            Section {
                LabeledContent { Text(verbatim: model.versions.app).textSelection(.enabled) } label: { Text("Version", bundle: .module) }
                LabeledContent { Text(verbatim: model.versions.backend).textSelection(.enabled) } label: { Text("Backend", bundle: .module) }
            }
            Section {
                link("About another.im", "https://another.im/about.html")
                link("Privacy Policy", "https://another.im/privacy.html")
                link("Source Code", "https://another.im/source.html")
                link("Contact Us", "https://another.im/contact.html")
            }
            Section {
                if let logs {
                    ShareLink(item: logs) { row("Share Logs", "square.and.arrow.up") }
                    Button(role: .destructive) {
                        confirmingDelete = true
                    } label: {
                        row("Delete Logs", "trash")
                    }
                } else {
                    Text("No log file is available", bundle: .module).foregroundStyle(.secondary)
                }
            } header: {
                Text("Diagnostics", bundle: .module)
            } footer: {
                Text("The app's log file, to send when something went wrong.", bundle: .module)
            }
        }
        .navigationTitle(Text("About", bundle: .module))
        .task { await readLogs() }
        .confirmationDialog(Text("Delete the current application log file?", bundle: .module), isPresented: $confirmingDelete, titleVisibility: .visible) {
            Button(role: .destructive) {
                Task {
                    do {
                        try await model.deleteLogs()
                    } catch {
                        logError = error.localizedDescription
                    }
                    await readLogs()
                }
            } label: {
                Text("Delete Logs", bundle: .module)
            }
        }
        .alert(Text("Log File", bundle: .module), isPresented: Binding(
            get: { logError != nil },
            set: { if !$0 { logError = nil } }
        )) {
            Button(role: .cancel) {} label: { Text("OK", bundle: .module) }
        } message: {
            Text(verbatim: logError ?? "")
        }
    }

    private func readLogs() async {
        do {
            logs = try await model.exportLogs()
        } catch {
            logs = nil
            logError = error.localizedDescription
        }
    }

    @ViewBuilder
    private func link(_ title: LocalizedStringKey, _ address: String) -> some View {
        if let url = URL(string: address) {
            Link(destination: url) { Text(title, bundle: .module) }
        }
    }
}

#Preview("Settings") {
    SettingsView(settings: .fixture(), accounts: .fixture())
}

#Preview("Settings, dark, large type") {
    SettingsView(settings: .fixture(), accounts: .fixture())
        .preferredColorScheme(.dark)
        .dynamicTypeSize(.accessibility2)
}
