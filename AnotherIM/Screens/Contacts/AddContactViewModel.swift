import SwiftUI

enum AddContactPhase: Equatable {
    case idle
    case inProgress
    case done
    case openSelfChat(BareJID)
    case failed(String)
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

    private let appEnv: AppEnvironment
    private var saveTask: Task<Void, Never>?

    /// How long the outcome is waited for before the write is taken as sent.
    private static let outcomeTimeout: Duration = .seconds(10)

    init(appEnv: AppEnvironment) {
        self.appEnv = appEnv
    }

    deinit {
        saveTask?.cancel()
    }

    var inputValid: Bool {
        ownerCredentials != nil && Self.makeContactJID(contactJID) != nil
    }

    func start() async {
        do {
            activeAccounts = try await appEnv.accounts()
                .filter(\.enabled)
                .map(\.bareJID)
                .sorted()
            ownerCredentials = ownerCredentials ?? activeAccounts.first
        } catch {
            addPhase = .failed(String(localized: .contactsAddErrorNoAccount))
        }
    }

    func stop() {
        saveTask?.cancel()
        saveTask = nil
    }

    func save() {
        guard addPhase != .inProgress else { return }
        guard let ownerCredentials else {
            addPhase = .failed(String(localized: .contactsAddErrorNoAccount))
            return
        }
        guard let contactJID = Self.makeContactJID(contactJID) else {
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
