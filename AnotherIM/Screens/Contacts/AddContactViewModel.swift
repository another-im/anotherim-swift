import another_xmpp
import SwiftUI

enum AddContactPhase: Equatable {
    case idle
    case inProgress
    case done
    case failed(String)
}

@MainActor final class AddContactViewModel: ObservableObject {
    @Published private(set) var addPhase: AddContactPhase = .idle
    @Published private(set) var activeAccounts: [BareJID] = []
    @Published var ownerCredentials: BareJID?
    @Published var contactJID: String = ""

    private let appEnv: AppEnvironment
    private var eventsTask: Task<Void, Never>?
    private var pendingOwner: BareJID?
    private var pendingContact: BareJID?

    init(appEnv: AppEnvironment) {
        self.appEnv = appEnv
    }

    deinit {
        eventsTask?.cancel()
    }

    var inputValid: Bool {
        ownerCredentials != nil && !contactJID.isEmpty && UniversalInputCollection.Validators.isEmail(contactJID)
    }

    func start() async {
        guard eventsTask == nil else { return }

        activeAccounts = await appEnv.clients.activeOwners().sorted()
        ownerCredentials = ownerCredentials ?? activeAccounts.first

        let events = await appEnv.clients.eventsStream()
        eventsTask = Task { [weak self] in
            for await runtimeEvent in events {
                self?.handle(runtimeEvent)
            }
        }
    }

    func stop() {
        eventsTask?.cancel()
        eventsTask = nil
    }

    func save() {
        guard addPhase != .inProgress else { return }
        guard let ownerCredentials else {
            addPhase = .failed(L10n.Contacts.Add.Error.noAccount)
            return
        }
        guard let contactJID = Self.makeContactJID(contactJID) else {
            addPhase = .failed(L10n.Contacts.Add.Error.invalidJid)
            return
        }

        pendingOwner = ownerCredentials
        pendingContact = contactJID
        addPhase = .inProgress

        let clients = appEnv.clients

        Task { [weak self] in
            do {
                try await clients.send(.init(
                    owner: ownerCredentials,
                    action: .roster(.setItem(jid: contactJID, name: nil, groups: []))
                ))
                try await clients.send(.init(
                    owner: ownerCredentials,
                    action: .presence(.subscribe(to: contactJID))
                ))
            } catch {
                self?.addPhase = .failed(L10n.Contacts.Add.Error.performing)
            }
        }
    }

    func resetPhase() {
        addPhase = .idle
    }

    private func handle(_ runtimeEvent: ClientRuntimeEvent) {
        guard addPhase == .inProgress, runtimeEvent.owner == pendingOwner else { return }

        switch runtimeEvent.event {
        case .roster(.changingFailed):
            addPhase = .failed(L10n.Contacts.Add.Error.performing)

        case let .roster(.rosterUpdated(items)):
            guard let pendingContact else { return }
            if items.contains(where: { $0.jid == pendingContact }) {
                addPhase = .done
            }

        default:
            break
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
