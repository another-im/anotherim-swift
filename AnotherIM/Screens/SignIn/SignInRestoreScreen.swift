import SwiftUI
import UniformTypeIdentifiers

/// "Restore a backup": a backup made by this app on another device
/// (`.aimbak` and its passphrase) or a portable XEP-0227 document and a
/// passphrase to lock this device's storage with, as anotherim-js's
/// `views/signin-restore.ts` asks for them. The restore itself is the
/// environment's (`AppEnvironment.restoreBackup`); once it is done the root
/// screen moves on to the restored accounts by itself.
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
        Form {
            Section {
                Text(String(
                    localized: "Restore.caption",
                    defaultValue: """
                    A backup made by this application on another device (.aimbak) and the passphrase it was sealed with, \
                    or a portable XMPP document (.xml, XEP-0227) from this or other software and a passphrase to lock \
                    this device's storage with.
                    """
                ))
                .font(.subheadline)
                .foregroundStyle(.secondary)
            }

            Section {
                Button {
                    picking = true
                } label: {
                    HStack {
                        Label(
                            model.file?.lastPathComponent ?? String(localized: "Restore.choose", defaultValue: "Choose a file…"),
                            systemImage: "doc"
                        )
                        .lineLimit(1)
                        .truncationMode(.middle)
                        Spacer()
                    }
                    .contentShape(Rectangle())
                }
                .disabled(model.busy)
            } header: {
                Text(String(localized: "Restore.file", defaultValue: "Backup file"))
            }

            Section {
                SecureField(String(localized: "Restore.passphrase", defaultValue: "Passphrase"), text: $model.passphrase)
                    .textContentType(.password)
                    .submitLabel(.go)
                    .focused($passphraseFocused)
                    .onSubmit {
                        Task { await model.restore() }
                    }
                    .disabled(model.busy)
            } header: {
                Text(String(localized: "Restore.passphrase", defaultValue: "Passphrase"))
            } footer: {
                if !model.problem.isEmpty {
                    Text(model.problem)
                        .foregroundStyle(.red)
                }
            }

            Section {
                Button {
                    passphraseFocused = false
                    Task { await model.restore() }
                } label: {
                    HStack(spacing: 8) {
                        if model.busy {
                            ProgressView()
                        }
                        Text(model.busy
                            ? String(localized: "Restore.restoring", defaultValue: "Restoring…")
                            : String(localized: "Restore.go", defaultValue: "Restore"))
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(!model.ready)
            }
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
        }
        .navigationTitle(String(localized: "SignIn.way.restore", defaultValue: "Restore a backup"))
        .navigationBarTitleDisplayMode(.large)
        .toolbar(.visible, for: .navigationBar)
        .navigationBarBackButtonHidden(model.busy)
        .scrollDismissesKeyboard(.interactively)
        .fileImporter(isPresented: $picking, allowedContentTypes: SignInRestoreModel.accepted) { result in
            if case .success(let url) = result {
                model.file = url
            }
        }
    }
}

/// The restore screen's state: the file, the passphrase, and the refusal.
@MainActor
final class SignInRestoreModel: ObservableObject {
    /// `.aimbak` has no type of its own, and `.xml` is one: either restores
    /// (web's `RESTORE_ACCEPT`), so any file can be picked and the backend's
    /// `inspect_backup` says what it is.
    static let accepted: [UTType] = [.data, .xml]

    @Published var file: URL? {
        didSet { problem = "" }
    }

    @Published var passphrase = "" {
        didSet { problem = "" }
    }

    @Published private(set) var busy = false
    /// What is missing, or what the backend refused the restore for.
    @Published private(set) var problem = ""

    private let perform: @MainActor (URL, String) async -> String?

    /// `perform` restores and answers the error text, or nil.
    init(perform: @escaping @MainActor (URL, String) async -> String?) {
        self.perform = perform
    }

    var ready: Bool {
        file != nil && !passphrase.isEmpty && !busy
    }

    func restore() async {
        guard !busy else { return }
        guard let file else {
            // The button is off for this, but Return in the field is not.
            problem = String(localized: "Restore.needFile", defaultValue: "Choose the backup file first.")
            return
        }
        guard !passphrase.isEmpty else {
            problem = String(
                localized: "Restore.needPassphrase",
                defaultValue: "A passphrase is needed: the one the backup was sealed with, or one to lock this device with."
            )
            return
        }
        busy = true
        let error = await perform(file, passphrase)
        busy = false
        // An empty text is a cancelled Face ID sheet: nothing to say.
        if let error, !error.isEmpty {
            problem = error
        }
    }
}
