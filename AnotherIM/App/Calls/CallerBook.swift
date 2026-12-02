import Foundation

/// Who may ring and the name a call shows: the roster as `roster get` answers, and the device's copy of it
/// for the call tier, which cannot read it (`CallerMirror`).
@MainActor
final class CallerBook {
    private var mirror: CallerMirror
    private let url: URL?
    private let api: TackyAPI
    private let log: (String, (any Error)?) -> Void

    init(api: TackyAPI, url: URL?, log: @escaping (String, (any Error)?) -> Void) {
        self.api = api
        self.url = url
        self.log = log
        mirror = CallerMirror.load(from: url)
    }

    /// The roster name, or the bare JID; the copy's in the call tier.
    func name(_ peer: BareJID, account: BareJID) async -> String {
        await refresh(account)
        return mirror.name(peer.rawValue, account: account.rawValue) ?? peer.rawValue
    }

    /// A roster item of the account. In the call tier, where the roster cannot be read, the copy says; an
    /// account whose roster was never read is let ring, as declining every contact would be worse.
    func isKnown(_ peer: BareJID, account: BareJID) async -> Bool {
        if peer == account { return true }
        await refresh(account)
        return mirror.isKnown(peer.rawValue, account: account.rawValue) ?? true
    }

    /// A push from someone the server's roster does not name (mod_apush leaves `name` out) and the copy
    /// does not list. Nothing known of the account's roster lets it ring.
    func isStranger(_ push: AppCallPush, peer: BareJID) -> Bool {
        guard push.name == nil else { return false }
        if !push.account.isEmpty, push.account.lowercased() == peer.rawValue { return false }
        return mirror.isKnown(peer.rawValue, account: push.account) == false
    }

    /// The name a call-end push's placeholder call is reported under, for the Recents entry it leaves.
    func callEndName(_ end: AppCallEndPush) -> String {
        Self.callEndName(end, callers: mirror)
    }

    nonisolated static func callEndName(_ end: AppCallEndPush, callers: CallerMirror) -> String {
        let caller = end.caller.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !caller.isEmpty else { return "another.im" }
        return callers.name(caller, account: end.account) ?? caller
    }

    /// `roster get`, the copy kept with what it answers; nil when the roster is not served (storage `call`)
    /// or the request failed.
    @discardableResult
    func refresh(_ account: BareJID) async -> [RosterItem]? {
        guard let rows = try? await api.rosterGet(account.rawValue) else { return nil }
        var next = mirror
        next.set(account: account.rawValue, rows: rows)
        if next != mirror {
            mirror = next
            save()
        }
        return rows
    }

    func remove(account: BareJID) {
        mirror.remove(account: account.rawValue)
        save()
    }

    /// The store is gone: nothing of its roster stays on the device.
    func forget() {
        mirror = CallerMirror()
        save()
    }

    private func save() {
        do {
            try mirror.save(to: url)
        } catch {
            log("caller mirror not saved", error)
        }
    }
}
