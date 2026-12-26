import Foundation

/// A comparison with another device of the account, as the sheet shows it.
struct OwnVerifySession: Identifiable, Equatable {
    let account: BareJID
    var session: TackyTypes.VerifySession
    /// what the device is known by when it gave itself no name: its client, else its resource
    var known = ""

    var id: String { "\(account.rawValue) \(session.device)" }
    var isRunning: Bool { session.state != "done" && session.state != "cancelled" }
    /// the other device's own name, else its client or resource, else its number
    var deviceName: String { OwnVerify.deviceName(session.label, known: known, device: session.device) }
}

/// A device of the account nobody decided about, online now.
struct OwnVerifyReminder: Equatable {
    let account: BareJID
    let devices: [TackyTypes.OmemoTrust]
    /// the devices' clients or resources, by device id (`OwnVerify.known`)
    var known: [Int: String] = [:]

    func name(_ device: TackyTypes.OmemoTrust) -> String {
        OwnVerify.deviceName(device.label ?? "", known: known[device.device] ?? "", device: device.device)
    }
}

/// The account's own devices verified by comparing (libtacky `verify`, https://ns.another.im/verify/0; since
/// libtacky 1.4 the only way one becomes trusted). libtacky runs the exchange; the app's part is the sheet for
/// one session at a time, the other device's request opening it unasked, and the reminder of devices nobody
/// decided about while they are online.
@MainActor
final class OwnVerify: ObservableObject {
    /// The session on screen.
    @Published private(set) var shown: OwnVerifySession?
    /// The undecided devices online, per account, as libtacky last named them.
    @Published private(set) var undecided: [BareJID: [TackyTypes.OmemoTrust]] = [:]
    /// what the unnamed devices are known by, by account then device id
    @Published private(set) var known: [BareJID: [Int: String]] = [:]
    /// The reminders the person closed: back when the device is seen online again.
    @Published private(set) var hidden: Set<String> = []

    private let api: @MainActor () -> TackyAPI?

    init(api: @escaping @MainActor () -> TackyAPI?) {
        self.api = api
    }

    nonisolated static func deviceName(_ label: String, known: String = "", device: Int) -> String {
        let name = label.isEmpty ? known : label
        return name.isEmpty ? String(localized: "OwnVerify.device", defaultValue: "Device \(String(device))") : name
    }

    private static func key(_ account: BareJID, _ device: Int) -> String { "\(account.rawValue) \(device)" }

    /// The first account's devices to remind of, without those closed and the one being compared.
    var reminder: OwnVerifyReminder? {
        for account in undecided.keys.sorted(by: { $0.rawValue < $1.rawValue }) {
            let devices = (undecided[account] ?? []).filter { device in
                !hidden.contains(Self.key(account, device.device))
                    && !(shown?.account == account && shown?.session.device == device.device && shown?.isRunning == true)
            }
            if !devices.isEmpty { return OwnVerifyReminder(account: account, devices: devices, known: known[account] ?? [:]) }
        }
        return nil
    }

    // MARK: Events

    nonisolated static func wants(_ event: XMPPEvent) -> Bool {
        switch event.kind {
        case .verifySession, .verifyUndecided, .omemoTrustChanged, .accountRemoved, .storageLocked: true
        default: false
        }
    }

    func handle(_ event: XMPPEvent) {
        if case .storageLocked = event.kind {
            // the sessions end with the store; the reminder is told again after the unlock
            shown = nil
            undecided = [:]
            return
        }
        guard let account = event.account else { return }
        switch event.kind {
        case .verifySession(let session):
            took(session, account: account)

        case .verifyUndecided(let devices):
            // the event names only the devices that just came online: they are reminded of again, and the whole
            // list is read
            hidden.subtract(devices.map { Self.key(account, $0.device) })
            Task { await readUndecided(account) }

        case .omemoTrustChanged(let jid, _) where (try? BareJID(jid)) == account:
            Task { await readUndecided(account) }

        case .accountRemoved:
            undecided[account] = nil
            known[account] = nil
            hidden = hidden.filter { !$0.hasPrefix(account.rawValue + " ") }
            if shown?.account == account { shown = nil }

        default:
            break
        }
    }

    /// The session on screen moves on; another device's request opens the sheet when nothing runs in it. A
    /// request from the device being compared takes the sheet over: libtacky ended ours for it (`conflict`).
    private func took(_ session: TackyTypes.VerifySession, account: BareJID) {
        let next = self.session(session, account: account)
        if let shown, shown.account == account, shown.session.sid == session.sid {
            self.shown = next
        } else if next.isRunning, session.role == "responder", shown?.isRunning != true {
            shown = next
        }
    }

    /// After the unlock, or an account switched on: what waited while nobody listened.
    func pull(_ accounts: [BareJID]) async {
        for account in accounts {
            await readUndecided(account)
            guard shown == nil, let api = api(), let sessions = try? await api.verifySessions(account.rawValue),
                  let waiting = sessions.first(where: { $0.role == "responder" && $0.state != "done" && $0.state != "cancelled" })
            else { continue }
            shown = session(waiting, account: account)
        }
    }

    private func session(_ session: TackyTypes.VerifySession, account: BareJID) -> OwnVerifySession {
        OwnVerifySession(account: account, session: session, known: known[account]?[session.device] ?? "")
    }

    /// The devices still undecided and online: a device decided about leaves the reminder.
    func readUndecided(_ account: BareJID) async {
        guard let api = api(), let devices = try? await api.verifyUndecided(account.rawValue) else { return }
        await name(devices, account: account)
        let online = devices.filter { $0.online == true }
        if online.isEmpty {
            undecided[account] = nil
        } else {
            undecided[account] = online
        }
    }

    /// The unnamed devices by the client of the resource they wrote from, else by that resource; a session on
    /// screen with one of them takes its name.
    private func name(_ devices: [TackyTypes.OmemoTrust], account: BareJID) async {
        let unnamed = devices.filter { ($0.label ?? "").isEmpty && !($0.resource ?? "").isEmpty }
        guard !unnamed.isEmpty, let api = api() else { return }
        let clients = await DeviceName.clients(api, account: account.rawValue, jid: account.rawValue)
        for device in unnamed {
            let resource = device.resource ?? ""
            known[account, default: [:]][device.device] = DeviceName.name(label: "", client: clients[resource], resource: resource)
        }
        if let shown, shown.account == account, let name = known[account]?[shown.session.device] { self.shown?.known = name }
    }

    // MARK: The person's part

    /// Verify pressed: ask the device, and show the session.
    func start(_ account: BareJID, device: Int) async throws {
        guard let api = api() else { throw XMPPError.notRunning }
        let session = try await api.verifyStart(account.rawValue, device: device)
        shown = self.session(session, account: account)
    }

    /// "They match".
    func confirm() async throws {
        try await act { api, shown in try await api.verifyConfirm(shown.account.rawValue, sid: shown.session.sid) }
    }

    /// "They don't match": ends it on both devices, and says so.
    func mismatch() async throws {
        try await act { api, shown in try await api.verifyCancel(shown.account.rawValue, sid: shown.session.sid, reason: "mismatch") }
    }

    /// The code the other device shows, scanned or pasted.
    func scan(_ uri: String) async throws {
        try await act { api, shown in try await api.verifyScan(shown.account.rawValue, sid: shown.session.sid, uri: uri) }
    }

    private func act(_ call: (TackyAPI, OwnVerifySession) async throws -> TackyTypes.VerifySession) async throws {
        guard let api = api(), let shown else { return }
        let session = try await call(api, shown)
        if self.shown?.id == shown.id, self.shown?.session.sid == session.sid {
            self.shown?.session = session
        }
    }

    /// The sheet closed: a running session ends on both devices; then a request that waited behind it comes up.
    func close() async {
        guard let closed = shown else { return }
        shown = nil
        guard let api = api() else { return }
        if closed.isRunning {
            _ = try? await api.verifyCancel(closed.account.rawValue, sid: closed.session.sid, reason: "user")
        }
        guard shown == nil, let sessions = try? await api.verifySessions(closed.account.rawValue),
              let waiting = sessions.first(where: { $0.role == "responder" && $0.state != "done" && $0.state != "cancelled" && $0.sid != closed.session.sid })
        else { return }
        shown = session(waiting, account: closed.account)
    }

    /// Decline: the device is refused, nothing is encrypted to it. False when its key is not `fingerprint` any more.
    func decline(_ account: BareJID, device: Int, fingerprint: String) async -> Bool {
        guard let api = api() else { return true }
        return await api.omemoTrust(account.rawValue, jid: account.rawValue, device: device, state: "untrusted", fingerprint: fingerprint)
    }

    /// The reminder's cross: gone until the device is seen online again.
    func hide(_ reminder: OwnVerifyReminder) {
        hidden.formUnion(reminder.devices.map { Self.key(reminder.account, $0.device) })
    }
}
