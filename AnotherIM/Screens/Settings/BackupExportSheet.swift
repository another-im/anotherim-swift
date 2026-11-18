import SwiftUI
import UIKit

/// "Back up…" (anotherim-js views/backup-sheet.ts and state/backup.ts): the
/// install as one XEP-0227 document, either sealed under a passphrase of
/// its own (`.aimbak`) -- asked for twice, because a backup whose passphrase
/// was mistyped is a file nothing will ever open -- or plain (`.xml`), for
/// any XEP-0227 importer, which needs no passphrase and is only as private
/// as the file, so the sheet says so and offers to leave the passwords out.
///
/// The backend writes to a path, so the file goes to a folder of its own in
/// the temporary directory under the web's dated name, and the share sheet
/// takes it from there (Files, AirDrop, a mail); the folder goes when this
/// sheet does, so no copy of the backup outlives it on this device. A
/// folder an app killed meanwhile left behind is swept at the next start and
/// when the sheet opens, and the folder is readable only while the device is
/// unlocked. Either file is what "Restore a backup"
/// (`AppEnvironment.restoreBackup`) reads.
@MainActor
final class BackupExportModel: ObservableObject {
    @Published var format: TackyTypes.BackupFormat = .sealed
    @Published var passphrase = ""
    @Published var confirmation = ""
    /// Whether a portable document carries the accounts' passwords.
    @Published var passwords = true
    @Published private(set) var busy = false
    @Published private(set) var error = ""
    @Published private(set) var result: TackyTypes.BackupSummary?
    /// The file written, while this sheet keeps it.
    @Published private(set) var file: URL?

    private let api: TackyAPI?
    private let now: () -> Date
    private var folder: URL?

    init(api: TackyAPI?, now: @escaping () -> Date = Date.init) {
        self.api = api
        self.now = now
    }

    var isPlain: Bool {
        format == .plain
    }

    /// The second passphrase typed and not the first: said under the fields.
    var mismatch: Bool {
        !isPlain && !confirmation.isEmpty && confirmation != passphrase
    }

    var canBackUp: Bool {
        guard !busy, api != nil else { return false }
        return isPlain || (!passphrase.isEmpty && confirmation == passphrase)
    }

    /// `another-im-2026-09-23.aimbak` (or `.xml`): dated in local time, so
    /// two backups do not overwrite each other (`defaultBackupName`).
    static func fileName(on date: Date, format: TackyTypes.BackupFormat, calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        let stamp = String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
        return "another-im-\(stamp).\(format == .plain ? "xml" : "aimbak")"
    }

    var fileName: String {
        file?.lastPathComponent ?? Self.fileName(on: now(), format: format)
    }

    /// Write the backup; true once the file is there to share.
    @discardableResult
    func backUp() async -> Bool {
        guard canBackUp, let api else { return false }
        busy = true
        error = ""
        result = nil
        discard()
        defer { busy = false }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("\(Self.stagingPrefix)\(UUID().uuidString)", isDirectory: true)
        let target = folder.appendingPathComponent(Self.fileName(on: now(), format: format))
        do {
            try FileManager.default.createDirectory(
                at: folder,
                withIntermediateDirectories: true,
                attributes: [.protectionKey: FileProtectionType.complete]
            )
            self.folder = folder
            result = try await api.storageExportBackup(
                path: target.path,
                format: format,
                passphrase: passphrase,
                passwords: passwords
            )
            // What the backend creates inherits the folder's class; said
            // again for the file itself.
            try? FileManager.default.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: target.path)
            file = target
            return true
        } catch {
            discard()
            self.error = XMPPError.from(error).message
            return false
        }
    }

    /// The staging folders' prefix in the temporary directory.
    nonisolated static let stagingPrefix = "backup-"

    /// Remove every staged backup folder `directory` holds: one left there
    /// when the app was killed while it was written or shared.
    nonisolated static func sweepStaged(in directory: URL = FileManager.default.temporaryDirectory) {
        let manager = FileManager.default
        guard let names = try? manager.contentsOfDirectory(atPath: directory.path) else { return }
        for name in names where name.hasPrefix(stagingPrefix) {
            try? manager.removeItem(at: directory.appendingPathComponent(name, isDirectory: true))
        }
    }

    /// Remove the written file and its folder.
    func discard() {
        if let folder {
            try? FileManager.default.removeItem(at: folder)
        }
        folder = nil
        file = nil
    }
}

struct BackupExportSheet: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var model: BackupExportModel
    @State private var sharing: BackupShareItem?

    init(appEnv: AppEnvironment) {
        _model = StateObject(wrappedValue: {
            // No other sheet is up: whatever is staged was left behind.
            BackupExportModel.sweepStaged()
            return BackupExportModel(api: try? appEnv.api())
        }())
    }

    var body: some View {
        NavigationStack {
            Group {
                if let result = model.result, let file = model.file {
                    summary(result, file: file)
                } else {
                    form
                }
            }
            .navigationTitle(model.result == nil
                ? String(localized: "Backup.title", defaultValue: "Back up")
                : String(localized: "Backup.done.title", defaultValue: "Backed up"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if model.result == nil {
                        Button(.globalCancel) { dismiss() }
                            .disabled(model.busy)
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if model.result == nil {
                        Button(String(localized: "Backup.action", defaultValue: "Back up")) {
                            Task { await backUp() }
                        }
                        .disabled(!model.canBackUp)
                    } else {
                        Button(String(localized: "Backup.done", defaultValue: "Done")) { dismiss() }
                    }
                }
            }
        }
        .interactiveDismissDisabled(model.busy)
        .sheet(item: $sharing) { item in
            BackupActivityView(items: [item.url])
        }
        .onDisappear {
            model.discard()
        }
    }

    private func backUp() async {
        if await model.backUp(), let file = model.file {
            sharing = BackupShareItem(url: file)
        }
    }
}

private extension BackupExportSheet {
    var form: some View {
        Form {
            SharedSection {
                Picker(selection: $model.format) {
                    Text(String(localized: "Backup.format.sealed", defaultValue: "Encrypted backup (.aimbak)"))
                        .tag(TackyTypes.BackupFormat.sealed)
                    Text(String(
                        localized: "Backup.format.plain",
                        defaultValue: "Portable document (.xml), for other XMPP software"
                    ))
                    .tag(TackyTypes.BackupFormat.plain)
                } label: {
                    EmptyView()
                }
                .pickerStyle(.inline)
                .labelsHidden()
                .disabled(model.busy)
            } header: {
                Text(String(localized: "Backup.format", defaultValue: "Format"))
            } footer: {
                Text(model.isPlain ? Self.plainCaption : Self.sealedCaption)
            }

            if model.isPlain {
                SharedSection {
                    Toggle(
                        String(localized: "Backup.passwords", defaultValue: "Include account passwords"),
                        isOn: $model.passwords
                    )
                    .tint(SharedStyle.Colors.Elements.active)
                    .disabled(model.busy)
                }
            } else {
                SharedSection {
                    SecureField(String(localized: "Backup.passphrase", defaultValue: "Passphrase"), text: $model.passphrase)
                        .textContentType(.newPassword)
                    SecureField(
                        String(localized: "Backup.passphrase.repeat", defaultValue: "Repeat the passphrase"),
                        text: $model.confirmation
                    )
                    .textContentType(.newPassword)
                } footer: {
                    if model.mismatch {
                        Text(String(localized: "Backup.passphrase.mismatch", defaultValue: "They don’t match yet"))
                            .foregroundStyle(SharedStyle.Colors.Status.red)
                    }
                }
                .disabled(model.busy)
            }

            if model.busy {
                SharedSection {
                    HStack(spacing: SharedStyle.Space.x4) {
                        ProgressView()
                        Text(String(localized: "Backup.writing", defaultValue: "Writing \(model.fileName)…"))
                            .foregroundStyle(SharedStyle.Colors.Text.sub)
                    }
                }
            } else if !model.error.isEmpty {
                SharedSection {
                    Text(model.error)
                        .foregroundStyle(SharedStyle.Colors.Status.red)
                }
            }
        }
    }

    /// What went in, the size and the accounts: the reader's only chance to
    /// notice a backup made before an account was added.
    func summary(_ result: TackyTypes.BackupSummary, file: URL) -> some View {
        Form {
            SharedSection {
                VStack(alignment: .leading, spacing: SharedStyle.Space.x4) {
                    Text(file.lastPathComponent)
                        .font(SharedStyle.Fonts.callout.weight(.semibold))
                    Text(ByteCountFormatter.string(fromByteCount: Int64(result.bytes), countStyle: .file))
                        .font(SharedStyle.Fonts.subheadline)
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                }
            } footer: {
                Text(String(
                    localized: "Backup.done.footer",
                    defaultValue: "Share it now: it’s removed from here when this sheet closes"
                ))
            }

            SharedSection {
                if result.accounts.isEmpty {
                    Text(String(localized: "Backup.done.noAccounts", defaultValue: "No accounts in it"))
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                } else {
                    ForEach(result.accounts, id: \.self) { account in
                        Text(account)
                    }
                }
            } header: {
                Text(String(localized: "Backup.done.accounts", defaultValue: "Accounts"))
            }

            SharedSection {
                Button {
                    sharing = BackupShareItem(url: file)
                } label: {
                    Label(String(localized: "Backup.share", defaultValue: "Share…"), systemImage: "square.and.arrow.up")
                }
            }
        }
    }

    static let sealedCaption = String(
        localized: "Backup.sealed.caption",
        defaultValue: "Opens only with this passphrase. Lose it and the backup is gone"
    )

    static let plainCaption = String(
        localized: "Backup.plain.caption",
        defaultValue: "XEP-0227. Not encrypted: anyone with the file can read it, passwords included"
    )
}

private struct BackupShareItem: Identifiable {
    let id = UUID()
    let url: URL
}

private struct BackupActivityView: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context _: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_: UIActivityViewController, context _: Context) {}
}
