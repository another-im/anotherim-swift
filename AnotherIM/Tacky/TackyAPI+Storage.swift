import Foundation

// MARK: - Storage

extension TackyAPI {
    func storageStatus() async throws -> StorageStatus {
        StorageStatus(wire: try await backend.request(TackyWire.Storage.status()).stringValue)
    }

    func storageLockInfo() async throws -> StorageLockInfo {
        // `info` on the wire (storage.tcl routes it to lock_info, a name snit
        // keeps for itself); only `storage/info` has a reply schema, and any
        // other spelling brings the dict back as one JSON string.
        StorageLockInfo(try await backend.request(TackyWire.Storage.info()))
    }

    /// Open a locked store with the PIN slot; `deviceKey` (32 bytes, K1) when
    /// the slot was bound to the device. On a split store (libtacky 1.0.4)
    /// `mainDeviceKey` is K2 as bound into the main tier's PIN slot and
    /// `mainKey` K2 for its device slot; without either the request opens
    /// the call tier only (`call`), and from `call` it opens the main tier.
    /// Both are ignored by an unsplit store. Rejects with the backend's
    /// words; "incorrect pin" after a split unlock from `locked` leaves the
    /// store in `call`.
    func storageUnlock(pin: String, deviceKey: Data?, mainDeviceKey: Data? = nil, mainKey: Data? = nil) async throws {
        _ = try await backend.request(TackyWire.Storage.unlock(
            deviceKey: deviceKey,
            mainDeviceKey: mainDeviceKey,
            mainKey: mainKey,
            pin: pin
        ))
    }

    func storageUnlock(passphrase: String) async throws {
        _ = try await backend.request(TackyWire.Storage.unlock(passphrase: passphrase))
    }

    /// Open the store with the device slot (K1, `key`), and on a split store
    /// the main tier's device slot with K2 (`mainKey`). K1 alone is a
    /// background wake's: `call` on a split store. From `call` the call tier
    /// is not asked again, so K2 alone is enough.
    func storageUnlock(deviceKey: Data?, mainKey: Data? = nil) async throws {
        _ = try await backend.request(TackyWire.Storage.unlock(key: deviceKey, mainKey: mainKey))
    }

    /// Split an unlocked, unsplit store into the call tier (accounts.db, its
    /// key unchanged) and the main tier (every per-account store re-encrypted
    /// under a new key, keyring `data.keys`), with a main slot for each
    /// secret given: `pin` (checked against the call tier, with `deviceKey`
    /// when its PIN slot is bound) bound to `mainDeviceKey`, `mainKey` for
    /// the device slot, `passphrase`. A staged migration: it takes as long
    /// as re-writing every account's history.
    func storageSplit(
        pin: String? = nil,
        deviceKey: Data? = nil,
        mainKey: Data? = nil,
        mainDeviceKey: Data? = nil,
        passphrase: String? = nil
    ) async throws {
        _ = try await backend.request(TackyWire.Storage.split(
            deviceKey: deviceKey,
            mainDeviceKey: mainDeviceKey,
            mainKey: mainKey,
            passphrase: passphrase,
            pin: pin
        ))
    }

    /// Add the main tier's passphrase slot on a split store whose passphrase
    /// opens the call tier but not yet the main one.
    func storageSetPassphrase(_ passphrase: String) async throws {
        _ = try await backend.request(TackyWire.Storage.setPassphrase(passphrase: passphrase))
    }

    /// Encrypt a plaintext store now, under this passphrase (the first
    /// secret; a PIN is added with `storageSetPin`).
    func storageEncrypt(passphrase: String) async throws {
        _ = try await backend.request(TackyWire.Storage.encrypt(passphrase: passphrase))
    }

    /// Encrypt a plaintext store with the device key (K1) as its first and
    /// only slot: no passphrase or PIN at all, the 32 bytes kept in the
    /// Keychain (`AppDeviceKey`). Losing them loses the data.
    func storageEncrypt(deviceKey: Data) async throws {
        _ = try await backend.request(TackyWire.Storage.encrypt(key: deviceKey))
    }

    /// Encrypt a plaintext store with a PIN as its first (and only) slot; a
    /// device key is bound to it afterwards with `storageSetPin`.
    func storageEncrypt(pin: String) async throws {
        _ = try await backend.request(TackyWire.Storage.encrypt(pin: pin))
    }

    /// Add or replace the PIN slot, two-factor with 32 host-held bytes (K1);
    /// on a split store the main tier's too, bound to `mainDeviceKey` (K2).
    func storageSetPin(_ pin: String, deviceKey: Data?, mainDeviceKey: Data? = nil) async throws {
        _ = try await backend.request(TackyWire.Storage.setPin(pin: pin, deviceKey: deviceKey, mainDeviceKey: mainDeviceKey))
    }

    /// Close the main tier and keep the call tier (`unlocked` to `call` on a
    /// split store): the messages' stores shut and K2 leaves libtacky's
    /// memory. Held back while a call or a transfer is on, then done by
    /// itself unless `cancel` asks it not to be.
    @discardableResult
    func storageCloseMain(cancel: Bool = false) async throws -> TackyTypes.StorageCloseMainReply {
        try await backend.call(TackyWire.Storage.closeMain(cancel: cancel ? true : nil))
    }

    func storageClearPin() async throws {
        _ = try await backend.request(TackyWire.Storage.clearPin())
    }

    /// The device slot (K1); a split store needs `mainKey` (K2) for the
    /// main tier's device slot beside it.
    func storageSetDeviceKey(_ key: Data, mainKey: Data? = nil) async throws {
        _ = try await backend.request(TackyWire.Storage.setDeviceKey(key: key, mainKey: mainKey))
    }

    func storageClearDeviceKey() async throws {
        _ = try await backend.request(TackyWire.Storage.clearDeviceKey())
    }

    func storageSetAutolock(seconds: Int) async throws {
        _ = try await backend.request(TackyWire.Storage.setAutolock(seconds: seconds))
    }

    func storageLock() async throws {
        _ = try await backend.request(TackyWire.Storage.lock())
    }

    func storageRequestEncrypt() async throws {
        _ = try await backend.request(TackyWire.Storage.requestEncrypt())
    }

    func storageRequestDecrypt() async throws {
        _ = try await backend.request(TackyWire.Storage.requestDecrypt())
    }

    func storageCancelPending() async throws {
        _ = try await backend.request(TackyWire.Storage.cancelPending())
    }

    /// Destroy the whole store and every key that opened it, locked or not:
    /// the "forgot the PIN" way out, after which the backend has a fresh,
    /// empty store (`storage <Destroyed>`).
    func storageDestroy() async throws {
        _ = try await backend.request(TackyWire.Storage.destroy())
    }

    func storageDecrypt() async throws {
        _ = try await backend.request(TackyWire.Storage.decrypt())
    }

    /// Write the install as a XEP-0227 document (`sealed` `.aimbak` under
    /// `passphrase`, or `plain` `.xml`).
    func storageExport(path: String, passphrase: String, format: String = "sealed", passwords: Bool = true) async throws -> JSONValue {
        try await backend.request(TackyWire.Storage.export(
            path: path,
            format: TackyTypes.BackupFormat(wire: format),
            passphrase: format == "sealed" ? passphrase : nil,
            passwords: passwords ? nil : false
        ))
    }

    func storageInspectBackup(path: String) async throws -> JSONValue {
        try await backend.request(TackyWire.Storage.inspectBackup(path: path))
    }

    /// Restore a backup onto a fresh, plaintext store with no accounts; the
    /// passphrase opens a sealed file and becomes the restored store's first
    /// slot either way, and the store is unlocked after it. A large history
    /// takes a while to unseal and write, longer than a request's usual wait.
    func storageImport(path: String, passphrase: String, pin: String = "") async throws -> JSONValue {
        try await backend.request(
            TackyWire.Storage.import(passphrase: passphrase, path: path, pin: pin.isEmpty ? nil : pin),
            timeout: .seconds(600)
        )
    }
}
