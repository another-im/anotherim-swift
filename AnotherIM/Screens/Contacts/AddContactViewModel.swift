import AnotherXMPPC
import SwiftUI

enum AddContactPhase: Equatable {
    case idle
    case inProgress
    case done
    case openSelfChat(BareJID)
    case failed(String)
}

@MainActor
final class AddContactViewModel: ObservableObject {
    @Published private(set) var addPhase: AddContactPhase = .idle
    @Published private(set) var activeAccounts: [BareJID] = []
    @Published var ownerCredentials: BareJID?
    @Published var contactJID = ""

    private let appEnv: AppEnvironment
    private var saveTask: Task<Void, Never>?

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

        addPhase = .inProgress
        saveTask = Task { [weak self] in
            guard let self else { return }
            do {
                let runtime = try appEnv.xmppRuntime()
                guard let clientID = await runtime.clientID(for: ownerCredentials) else {
                    throw XMPPError.from(code: AXC_STATUS_NOT_FOUND)
                }

                let rosterOperation = try await runtime.setRosterItem(
                    contactJID,
                    name: nil,
                    groups: [],
                    account: ownerCredentials
                )
                _ = try await runtime.waitForCompletion(rosterOperation, clientID: clientID)

                let subscriptionOperation = try await runtime.subscribe(
                    to: contactJID,
                    account: ownerCredentials
                )
                _ = try await runtime.waitForCompletion(subscriptionOperation, clientID: clientID)
                addPhase = .done
            } catch is CancellationError {
                addPhase = .idle
            } catch {
                addPhase = .failed(String(localized: .contactsAddErrorPerforming))
            }
        }
    }

    func resetPhase() {
        addPhase = .idle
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
