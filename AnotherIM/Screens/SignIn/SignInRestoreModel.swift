import SwiftUI
import UniformTypeIdentifiers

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
            problem = String(localized: "Restore.needFile", defaultValue: "Choose the backup file first")
            return
        }
        guard !passphrase.isEmpty else {
            problem = String(
                localized: "Restore.needPassphrase",
                defaultValue: "Enter the backup’s passphrase, or a new one for this device"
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
