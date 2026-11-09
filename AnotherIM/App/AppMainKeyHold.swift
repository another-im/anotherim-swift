import CryptoKit
import Foundation
import Security

// MARK: - The main key's hold
/// K2 (`AppPresenceKey`) kept while the app's process lives, so that the
/// messages' tier, closed whenever the phone locks or the app stays in the
/// background (`AppEnvironment.closeMainWhileAway`), opens again without a
/// prompt when the person comes back (the Android app's Relock.kt, the
/// user's "Kraken" rule of 2026-10-27: open while the app lives, the
/// fingerprint again once it was closed).
///
/// What makes it safe behind the lock screen: the copy is in memory only,
/// sealed (AES-GCM) under a wrapping key kept in the Keychain as
/// `WhenUnlockedThisDeviceOnly`, which iOS will not hand out while the
/// phone is locked (its class key is gone from memory seconds after the
/// lock). The wrapping key itself is never kept in memory: read, used and
/// let go. So while the phone is locked the process holds nothing that
/// opens the messages -- libtacky dropped K2 at `close_main` -- and once it
/// is unlocked, the copy opens. A new process finds no copy (memory) and
/// the wrapping key is replaced at the next hold, so the system's sheet is
/// asked again after the app was closed or killed.
@MainActor
final class AppMainKeyHold {
    private static let account = "main-key-hold"

    /// K2 sealed under the Keychain's wrapping key; nil when nothing is held.
    private var sealed: Data?

    var isHeld: Bool { sealed != nil }

    /// Keep K2 for the silent reopen, under a new wrapping key.
    func hold(_ key: Data) {
        do {
            let wrapping = SymmetricKey(size: .bits256)
            let wrappingData = wrapping.withUnsafeBytes { Data($0) }
            Self.deleteWrapping()
            try AppSharedKeychain.saveData(
                wrappingData,
                service: AppSharedKeychain.storeKeyService,
                account: Self.account,
                accessibility: kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            )
            sealed = try AES.GCM.seal(key, using: wrapping).combined
        } catch {
            drop()
        }
    }

    /// K2 again, while the phone is unlocked; nil when nothing is held or
    /// the wrapping key will not come out (a locked phone).
    func release() -> Data? {
        guard let sealed,
              let wrappingData = try? AppSharedKeychain.loadData(service: AppSharedKeychain.storeKeyService, account: Self.account),
              let box = try? AES.GCM.SealedBox(combined: sealed),
              let key = try? AES.GCM.open(box, using: SymmetricKey(data: wrappingData))
        else { return nil }
        return key
    }

    /// Nothing held any more: Lock now, the auto-lock, a reset, a failed
    /// reopen. The next opening asks the person.
    func drop() {
        sealed = nil
        Self.deleteWrapping()
    }

    private static func deleteWrapping() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: AppSharedKeychain.storeKeyService,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
    }
}

extension Notification.Name {
    /// The messages' tier opened again after it was closed while away
    /// (`AppEnvironment.reopenAfterAway`): the screens kept across it read
    /// again what came meanwhile.
    static let appMessagesReopened = Notification.Name("im.another.messagesReopened")
}
