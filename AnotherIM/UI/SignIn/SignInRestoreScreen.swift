import SwiftUI
import UniformTypeIdentifiers

/// "Restore a backup" (web's `views/signin-restore.ts`): this app's backup (`.aimbak`) with its passphrase, or a
/// portable XEP-0227 document with a new passphrase for this device. The restore is the environment's
/// (`AppEnvironment.restoreBackup`); once done the root screen moves on to the accounts by itself.
struct SignInRestoreScreen: View {
    @StateObject private var model: SignInRestoreModel
    @State private var picking = false
    @FocusState private var passphraseFocused: Bool

    init(env: AppEnvironment) {
        _model = StateObject(wrappedValue: SignInRestoreModel { file, passphrase in
            await env.restoreBackup(from: file, passphrase: passphrase)
        })
    }

    var body: some View {
        KitForm {
            KitSection(
                title: String(localized: "Restore.file", defaultValue: "Backup file"),
                note: String(
                    localized: "Restore.caption",
                    defaultValue: """
                    An encrypted backup (.aimbak) with its passphrase, or an XMPP document (.xml, XEP-0227) with a new \
                    passphrase for this device
                    """
                )
            ) {
                KitNavigationRow {
                    picking = true
                } label: {
                    KitRow(
                        model.file?.lastPathComponent ?? String(localized: "Restore.choose", defaultValue: "Choose a file…"),
                        systemImage: "doc",
                        tint: Color(.systemGray)
                    )
                }
                .disabled(model.busy)
            }

            Section {
                SecureField(String(localized: "Restore.passphrase", defaultValue: "Passphrase"), text: $model.passphrase)
                    .font(SharedStyle.Fonts.body)
                    .textContentType(.password)
                    .submitLabel(.go)
                    .focused($passphraseFocused)
                    .onSubmit {
                        Task { await model.restore() }
                    }
                    .disabled(model.busy)
            } header: {
                KitSectionTitle(text: String(localized: "Restore.passphrase", defaultValue: "Passphrase"))
            } footer: {
                if !model.problem.isEmpty {
                    KitSectionNote(text: model.problem, isProblem: true)
                }
            }

            Section {
                Button {
                    passphraseFocused = false
                    Task { await model.restore() }
                } label: {
                    SignInButtonLabel(
                        title: model.busy
                            ? String(localized: "Restore.restoring", defaultValue: "Restoring…")
                            : String(localized: "Restore.go", defaultValue: "Restore"),
                        isWorking: model.busy
                    )
                }
                .buttonStyle(.kitPrimary)
                .disabled(!model.ready)
                .keyboardShortcut(.defaultAction)
                .signInButtonRow()
            }
        }
        .signInScreenChrome(String(localized: "SignIn.way.restore", defaultValue: "Restore a backup"), backHidden: model.busy)
        .fileImporter(isPresented: $picking, allowedContentTypes: SignInRestoreModel.accepted) { result in
            if case .success(let url) = result {
                model.file = url
            }
        }
    }
}
