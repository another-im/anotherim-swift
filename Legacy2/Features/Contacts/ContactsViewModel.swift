import another_xmpp
import Foundation
import SwiftUI

@MainActor
final class ContactsViewModel: ObservableObject {
    @Published var searchText = ""
    @Published var errorText: String?
    @Published private(set) var sections: [ContactsSection] = []
    @Published private(set) var activeClientCount = 0

    private let services: AppServices
    private(set) var clientEntries: [(owner: BareJID, client: XMPPClientProto)] = []
    private var tasks: [Task<Void, Never>] = []

    init(services: AppServices) {
        self.services = services
    }

    var filteredSections: [ContactsSection] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        guard !query.isEmpty else {
            return sections.filter { !$0.items.isEmpty }
        }

        return sections.compactMap { section in
            let items = section.items.filter { item in
                item.displayName.lowercased().contains(query) || item.jid.rawValue.contains(query)
            }

            guard !items.isEmpty else {
                return nil
            }

            return ContactsSection(owner: section.owner, items: items)
        }
    }

    var isEmpty: Bool {
        sections.allSatisfy(\.items.isEmpty)
    }

    var usesSections: Bool {
        activeClientCount > 1
    }

    func start() async {
        guard tasks.isEmpty else {
            return
        }

        clientEntries = services.activeClients()
        activeClientCount = clientEntries.count
        sections = clientEntries.map { entry in
            ContactsSection(owner: entry.owner, items: [])
        }

        for entry in clientEntries {
            tasks.append(
                Task { [weak self] in
                    await self?.observe(owner: entry.owner, client: entry.client)
                }
            )
        }
    }

    func stop() {
        for task in tasks {
            task.cancel()
        }
        tasks.removeAll()
    }

    func remove(_ row: ContactRow) async {
        guard let client = clientEntries.first(where: { $0.owner == row.owner })?.client else {
            return
        }

        await client.dispatch(.roster(.removeItem(row.item.jid)))
    }

    private func observe(owner: BareJID, client: XMPPClientProto) async {
        let eventStream = await services.events(for: owner)

        do {
            let items = try await client.rosterSnapshot()
            replace(owner: owner, items: items)
        } catch {
            errorText = String(describing: error)
        }

        guard let eventStream else {
            return
        }

        for await event in eventStream {
            guard !Task.isCancelled else {
                return
            }

            handle(event, owner: owner)
        }
    }

    private func handle(_ event: ClientEvent, owner: BareJID) {
        guard case let .roster(event) = event else {
            return
        }

        switch event {
        case let .rosterUpdated(items):
            replace(owner: owner, items: items)

        case let .itemUpdated(item):
            upsert(owner: owner, item: item)

        case let .itemRemoved(jid):
            remove(owner: owner, jid: jid)

        case let .changingFailed(reason), let .syncFailed(reason):
            errorText = reason
        }
    }

    private func replace(owner: BareJID, items: [RosterItem]) {
        update(owner: owner) { section in
            section.items = Self.sorted(items)
        }
    }

    private func upsert(owner: BareJID, item: RosterItem) {
        update(owner: owner) { section in
            section.items.removeAll { $0.jid == item.jid }
            section.items.append(item)
            section.items = Self.sorted(section.items)
        }
    }

    private func remove(owner: BareJID, jid: BareJID) {
        update(owner: owner) { section in
            section.items.removeAll { $0.jid == jid }
        }
    }

    private func update(owner: BareJID, change: (inout ContactsSection) -> Void) {
        if let index = sections.firstIndex(where: { $0.owner == owner }) {
            change(&sections[index])
        } else {
            var section = ContactsSection(owner: owner, items: [])
            change(&section)
            sections.append(section)
            sections.sort { left, right in
                left.owner < right.owner
            }
        }
    }

    private static func sorted(_ items: [RosterItem]) -> [RosterItem] {
        items.sorted { left, right in
            left.displayName.localizedCaseInsensitiveCompare(right.displayName) == .orderedAscending
        }
    }
}

struct ContactsSection: Identifiable, Equatable {
    let owner: BareJID
    var items: [RosterItem]

    var id: BareJID {
        owner
    }
}

struct ContactRow: Identifiable, Equatable {
    let owner: BareJID
    let item: RosterItem

    var id: String {
        "\(owner.rawValue)|\(item.jid.rawValue)"
    }
}

extension RosterItem {
    var displayName: String {
        guard let name, !name.isEmpty else {
            return jid.rawValue
        }

        return name
    }
}
