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
