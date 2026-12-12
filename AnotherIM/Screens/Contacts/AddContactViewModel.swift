import SwiftUI

enum AddContactPhase: Equatable {
    case idle
    case inProgress
    case done
    case openSelfChat(BareJID)
    case failed(String)
    /// the address is a room: joined, never added
    case isRoom(BareJID)
    /// its server gave no answer in time: it may be slow, so adding anyway is offered
    case unanswered(String)
}

/// What Add does with an address once `roster identify` said what it is (anotherim-js
/// state/identify.ts `vetContact`): a room is offered to join, an address that cannot be a
/// contact says why, a server that does not answer asks first. A person, a gateway's user, a
/// server or component and anything asked offline are added.
enum AddressVerdict: Equatable {
    case add(BareJID)
    case room(BareJID)
    case refuse(String)
    case askAnyway(String)

    init(_ id: TackyTypes.AddressIdentity, typed: BareJID) {
        let jid = (try? BareJID(id.jid)) ?? typed
        let domain = jid.domain
        switch id.kind {
        case "room" where id.protocol == "mix":
            self = .refuse(String(localized: "Contacts.Add.check.mix", defaultValue: "This app cannot join MIX channels."))

        case "room":
            self = .room(jid)

        case "invalid":
            self = .refuse(String(localized: "Contacts.Add.check.invalid", defaultValue: "Not a valid address."))

        case "unreachable" where id.reason == "remote-server-timeout":
            self = .askAnyway(String(localized: "Contacts.Add.check.noAnswer", defaultValue: "\(domain) does not answer."))

        case "unreachable":
            self = .refuse(String(localized: "Contacts.Add.check.notFound", defaultValue: "\(domain) was not found."))

        case "service" where !id.protocol.isEmpty:
            self = .refuse(String(localized: "Contacts.Add.check.roomService", defaultValue: "This is a room service, not a person."))

        default:
            self = .add(jid)
        }
    }
}

/// Add a contact (porting guide B1/D3): `roster add {acc, jid, name?}`, a
/// notify that also asks for their presence. The outcome is heard, not
/// answered: `roster Changed` for the JID means done, an `error` event for
/// the roster module means refused; after a while with neither the write is
/// taken as sent.
@MainActor
final class AddContactViewModel: ObservableObject {
    @Published private(set) var addPhase: AddContactPhase = .idle
    @Published private(set) var activeAccounts: [BareJID] = []
    @Published var ownerCredentials: BareJID?
    @Published var contactJID = ""
    @Published var contactName = ""
    /// The name an `xmpp:` link suggests for them: its author's choice,
    /// offered under the Name field and never filled in unasked (web's
    /// state/contact-name.ts); "" for none.
    @Published var suggestedName = ""
    /// What the account's linked gateways make of a text that is no
    /// address (a Telegram @username, a phone number, a Matrix ID).
    @Published private(set) var candidates: [GatewayCandidate] = []
    @Published var chosenCandidate: GatewayCandidate?
    @Published private(set) var isTranslating = false

    private let appEnv: AppEnvironment
    private var saveTask: Task<Void, Never>?
    private var translateTask: Task<Void, Never>?

    /// The pause before the gateways are asked: each asks its network.
    private static let translatePause: Duration = .milliseconds(500)

    /// How long the outcome is waited for before the write is taken as sent.
    private static let outcomeTimeout: Duration = .seconds(10)

    init(appEnv: AppEnvironment) {
        self.appEnv = appEnv
    }

    deinit {
        saveTask?.cancel()
        translateTask?.cancel()
    }

    var inputValid: Bool {
        ownerCredentials != nil && target != nil
    }

    /// Whom Add adds: the address typed, else the gateway's user chosen.
    private var target: BareJID? {
        Self.makeContactJID(contactJID) ?? chosenCandidate?.jid
    }

    /// The account reaches people on other networks by what they go by there.
    var reachesOtherNetworks: Bool {
        guard let ownerCredentials else { return false }
        return !GatewayList.shared.translators(of: ownerCredentials).isEmpty
            || GatewayList.shared.gateways(of: ownerCredentials).contains { $0.network == .matrix }
    }

    func start() async {
        do {
            activeAccounts = try await appEnv.accounts()
                .filter(\.enabled)
                .map(\.bareJID)
                .sorted()
            ownerCredentials = ownerCredentials ?? activeAccounts.first
            await readGateways()
        } catch {
            addPhase = .failed(String(localized: .contactsAddErrorNoAccount))
        }
    }

    /// The gateways of the account chosen and how it stands with each, read
    /// before the text is asked of them: another account's are not this one's.
    func readGateways() async {
        guard let owner = ownerCredentials, let api = try? appEnv.xmppRuntime().api else { return }
        if !GatewayList.shared.isLoaded(owner) {
            await GatewayList.shared.load(owner, api: api)
        }
        for entry in GatewayList.shared.gateways(of: owner) where entry.registers && entry.registered == nil {
            await GatewayList.shared.readRegistration(entry, api: api)
        }
        guard owner == ownerCredentials else { return }
        objectWillChange.send()
        translate()
    }

    func stop() {
        saveTask?.cancel()
        saveTask = nil
        translateTask?.cancel()
        translateTask = nil
    }

    /// A Telegram gateway the account could link to find the @username typed.
    var unlinkedTelegram: GatewayEntry? {
        let text = contactJID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let ownerCredentials, text.hasPrefix("@"), !text.contains(":") else { return nil }
        let gateways = GatewayList.shared.gateways(of: ownerCredentials)
        guard !gateways.contains(where: { $0.network == .telegram && $0.isLinked }) else { return nil }
        return gateways.first { $0.network == .telegram && $0.registers && $0.registered == false }
    }

    /// Ask the account's gateways what the text names, after a pause; an
    /// address needs no gateway.
    func translate() {
        translateTask?.cancel()
        candidates = []
        chosenCandidate = nil
        isTranslating = false
        let text = contactJID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let owner = ownerCredentials, !text.isEmpty, Self.makeContactJID(text) == nil,
              let api = try? appEnv.xmppRuntime().api else { return }
        let local = GatewayList.shared.gateways(of: owner).compactMap { GatewayCandidate.matrix(text, gateway: $0) }
        let translators = GatewayList.shared.translators(of: owner)
        candidates = local
        chosenCandidate = local.first
        guard !translators.isEmpty else { return }
        isTranslating = true
        translateTask = Task { [weak self] in
            try? await Task.sleep(for: Self.translatePause)
            guard !Task.isCancelled else { return }
            var found: [GatewayCandidate] = []
            await withTaskGroup(of: GatewayCandidate?.self) { group in
                for gateway in translators {
                    group.addTask { await GatewayCandidate.translate(text, gateway: gateway, api: api) }
                }
                for await candidate in group {
                    if let candidate { found.append(candidate) }
                }
            }
            guard !Task.isCancelled, let self else { return }
            let order = translators.map(\.jid)
            found.sort { (order.firstIndex(of: $0.gateway.jid) ?? 0) < (order.firstIndex(of: $1.gateway.jid) ?? 0) }
            candidates = local + found
            chosenCandidate = chosenCandidate ?? candidates.first
            isTranslating = false
        }
    }

    /// `anyway`: the server that did not answer is added all the same, asked no more.
    func save(anyway: Bool = false) {
        guard addPhase != .inProgress else { return }
        guard let ownerCredentials else {
            addPhase = .failed(String(localized: .contactsAddErrorNoAccount))
            return
        }
        guard let contactJID = target else {
            addPhase = .failed(String(localized: .contactsAddErrorInvalidJid))
            return
        }
        guard contactJID != ownerCredentials else {
            addPhase = .openSelfChat(ownerCredentials)
            return
        }
        let name = contactName.trimmingCharacters(in: .whitespacesAndNewlines)

        addPhase = .inProgress
        saveTask = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let runtime = try appEnv.xmppRuntime()
                guard await runtime.state(for: ownerCredentials).permitsOnlineActions else {
                    throw XMPPError.offline
                }
                var contactJID = contactJID
                if !anyway {
                    // offline or not answered: nothing is known against it, so it is added
                    let id = try? await runtime.api.rosterIdentify(ownerCredentials.rawValue, address: contactJID.rawValue)
                    switch id.map({ AddressVerdict($0, typed: contactJID) }) ?? .add(contactJID) {
                    case .add(let checked):
                        contactJID = checked

                    case .room(let room):
                        addPhase = .isRoom(room)
                        return

                    case .refuse(let why):
                        addPhase = .failed(why)
                        return

                    case .askAnyway(let why):
                        addPhase = .unanswered(why)
                        return
                    }
                }
                // Open the stream before the write so its outcome cannot slip by.
                let owner = ownerCredentials
                let events = await runtime.events { event in
                    guard event.account == owner else { return false }
                    switch event.kind {
                    case .rosterChanged, .backendError, .authError, .connError, .disconnected: return true
                    default: return false
                    }
                }
                await runtime.api.rosterAdd(
                    ownerCredentials.rawValue,
                    jid: contactJID.rawValue,
                    name: name.isEmpty ? nil : name
                )
                try await Self.awaitOutcome(events, owner: ownerCredentials, jid: contactJID)
                addPhase = .done
            } catch is CancellationError {
                addPhase = .idle
            } catch {
                let message = XMPPError.from(error).message
                addPhase = .failed(message.isEmpty ? String(localized: .contactsAddErrorPerforming) : message)
            }
        }
    }

    func resetPhase() {
        addPhase = .idle
    }

    /// `roster Changed` for the JID, or an `error` event from the roster
    /// module; silence for `outcomeTimeout` counts as sent.
    private static func awaitOutcome(_ events: AsyncStream<XMPPEvent>, owner: BareJID, jid: BareJID) async throws {
        let waiter = Task { () throws in
            for await event in events {
                guard event.account == owner else { continue }
                switch event.kind {
                case .rosterChanged(_, let changed):
                    if (try? BareJID(changed)) == jid || changed.isEmpty {
                        return
                    }

                case .backendError(let message):
                    if event.raw.args["module"].stringValue == "roster" {
                        throw XMPPError(.backend, message)
                    }

                case .authError(let failure):
                    throw XMPPError(.connectionFailed, failure.text ?? (failure.message.isEmpty ? XMPPError.offline.message : failure.message))

                case .connError(let message), .disconnected(let message):
                    throw XMPPError(.connectionFailed, message.isEmpty ? XMPPError.offline.message : message)

                default:
                    continue
                }
            }
        }
        let timer = Task {
            try await Task.sleep(for: outcomeTimeout)
            waiter.cancel()
        }
        defer { timer.cancel() }
        do {
            try await waiter.value
        } catch is CancellationError {
            // No word either way: the notify went out, and the roster push
            // will arrive when the server answers.
            return
        }
    }

    private static func makeContactJID(_ text: String) -> BareJID? {
        let trimmedText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let bareJID = try? BareJID(trimmedText)
        guard bareJID?.localpart != nil else { return nil }
        return bareJID
    }
}

extension BareJID: UniversalInputSelectionElement {
    var icon: Image? {
        nil
    }

    var text: String? {
        rawValue
    }
}

/// A gateway's user that what was typed names.
struct GatewayCandidate: Identifiable, Equatable, Sendable {
    let gateway: GatewayEntry
    let jid: BareJID

    var id: String { jid.rawValue }

    /// A Matrix ID at a Matrix gateway that names no one itself, as
    /// mod_matrix_gw writes its users: `@user:server` is `user%server@gateway`.
    static func matrix(_ text: String, gateway: GatewayEntry) -> GatewayCandidate? {
        guard gateway.network == .matrix, !gateway.translates, text.hasPrefix("@") else { return nil }
        let parts = text.dropFirst().split(separator: ":", maxSplits: 1).map(String.init)
        guard parts.count == 2, !parts[0].isEmpty, parts[1].contains("."),
              let jid = try? BareJID("\(parts[0])%\(parts[1])@\(gateway.jid)") else { return nil }
        return GatewayCandidate(gateway: gateway, jid: jid)
    }

    /// The gateway's own translation (jabber:iq:gateway); Telegram's takes a username without its @.
    static func translate(_ text: String, gateway: GatewayEntry, api: TackyAPI) async -> GatewayCandidate? {
        let address = gateway.network == .telegram && text.hasPrefix("@") ? String(text.dropFirst()) : text
        guard !address.isEmpty,
              let answer = try? await api.gatewayTranslate(gateway.account.rawValue, jid: gateway.jid, address: address),
              let jid = try? BareJID(answer), jid.localpart != nil else { return nil }
        return GatewayCandidate(gateway: gateway, jid: jid)
    }
}
