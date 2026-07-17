import Foundation
import SwiftUI

@MainActor
final class ChatsListViewModel: ObservableObject {
    @Published private(set) var chats: [BareJID: [ChatSummarySnapshot]] = [:]
    @Published private(set) var avatars: [BareJID: [BareJID: AvatarSnapshot]] = [:]
    @Published var searchString = "" {
        didSet {
            guard searchString != oldValue else { return }
            applyFilter()
        }
    }

    private let appEnv: AppEnvironment
    private var allChats: [BareJID: [ChatSummarySnapshot]] = [:]
    private var eventsTask: Task<Void, Never>?

    init(appEnv: AppEnvironment) {
        self.appEnv = appEnv
    }

    deinit {
        eventsTask?.cancel()
    }

    func activate() async {
        guard eventsTask == nil else { return }

        do {
            let runtime = try appEnv.xmppRuntime()
            let events = await runtime.events()
            eventsTask = Task { [weak self] in
                for await event in events {
                    guard !Task.isCancelled else { return }
                    await self?.handle(event, runtime: runtime)
                }
            }
            try await loadInitialSnapshots(runtime: runtime)
        } catch {
            stop()
        }

        await refresh()
    }

    func refresh() async {
        // guard !refreshing else { return }
        // refreshing = true
        // defer { refreshing = false }
        //
        // do {
        //     try await loadSnapshots()
        //     hasLoaded = true
        // } catch is CancellationError {
        //     return
        // } catch {
        //     hasLoaded = true
        //     changingPhase = .changingError
        // }
    }

    func stop() {
        eventsTask?.cancel()
        eventsTask = nil
    }

    private func loadInitialSnapshots(runtime: XMPPRuntime) async throws {
        let accounts = try await appEnv.accounts().filter(\.enabled)
        for account in accounts {
            let owner = account.bareJID
            if let snapshot = try? await runtime.chatSnapshot(for: owner) {
                update(snapshot, for: owner)
                await refreshAvatars(for: snapshot.items, owner: owner, runtime: runtime)
            }
        }
    }

    private func handle(_ event: XMPPEvent, runtime: XMPPRuntime) async {
        guard let owner = event.account else { return }

        switch event.kind {
        case .chatsChanged(let snapshot):
            update(snapshot, for: owner)
            await refreshAvatars(for: snapshot.items, owner: owner, runtime: runtime)

        case .avatarChanged(let jid, let avatar):
            if let avatar {
                avatars[owner, default: [:]][jid] = avatar
            } else {
                avatars[owner]?[jid] = nil
            }

        case .initialSyncComplete:
            if let snapshot = try? await runtime.chatSnapshot(for: owner) {
                update(snapshot, for: owner)
                await refreshAvatars(for: snapshot.items, owner: owner, runtime: runtime)
            }

        default:
            break
        }
    }

    private func refreshAvatars(
        for items: [ChatSummarySnapshot],
        owner: BareJID,
        runtime: XMPPRuntime
    ) async {
        var values = avatars[owner] ?? [:]
        let currentJIDs = Set(items.map(\.peerJID))
        values = values.filter { currentJIDs.contains($0.key) }

        for item in items {
            if let avatar = try? await runtime.avatarSnapshot(for: item.peerJID, account: owner) {
                values[item.peerJID] = avatar
            } else {
                values.removeValue(forKey: item.peerJID)
            }
        }
        avatars[owner] = values
    }

    private func update(_ snapshot: ChatSnapshot, for owner: BareJID) {
        allChats[owner] = snapshot.items
        applyFilter()
    }

    private func applyFilter() {
        let query = searchString
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()

        guard !query.isEmpty else {
            chats = allChats
            return
        }

        chats = allChats.reduce(into: [:]) { result, entry in
            let values = entry.value.filter { chat in
                chat.peerJID.rawValue.lowercased().contains(query)
                    || chat.title.lowercased().contains(query)
                    || chat.preview?.lowercased().contains(query) == true
            }
            if !values.isEmpty {
                result[entry.key] = values
            }
        }
    }
}
