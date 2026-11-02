import AnotherModels
import Foundation

extension ChatDetailsClient {
    /// The details page over the backend. The header is the conversation's
    /// (one reading of presence, members, blocking and OMEMO for both), the
    /// mute and the room's leave the chat list's; the roster and the room's
    /// own state are read here, the room through `RoomService` as the old
    /// group page did.
    @MainActor
    static func live(_ env: AppEnvironment, conversation: ConversationClient, chatList: ChatListClient) -> ChatDetailsClient {
        func api() throws -> TackyAPI { try env.api() }

        /// The API, when the account is online: a roster write sent offline goes nowhere.
        func online(_ chat: ChatID) async throws -> TackyAPI {
            let runtime = try env.xmppRuntime()
            guard let account = try? BareJID(chat.account), await runtime.state(for: account).permitsOnlineActions else {
                throw XMPPError.offline
            }
            return runtime.api
        }

        func throwing(_ body: () async throws -> Void) async throws {
            do { try await body() } catch { throw XMPPError.from(error) }
        }

        func room(_ chat: ChatID) throws -> RoomService {
            RoomService(api: try api(), account: chat.account, room: chat.jid)
        }

        /// The chat list's row of the chat; the mute and leave calls want one.
        func row(_ chat: ChatID, isRoom: Bool) async -> ChatSummary {
            let entries = (try? await api().chatList(chat.account)) ?? []
            let entry = entries.first { ChatEntry.stripJoin($0.jid).lowercased() == chat.jid.lowercased() }
            return entry.map { ChatSummary($0, account: chat.account) } ?? ChatSummary(id: chat, title: chat.jid, isRoom: isRoom)
        }

        func contact(_ chat: ChatID, header: ChatHeader) async -> ContactDetails {
            guard let api = try? api() else { return ContactDetails() }
            let item = ((try? await api.rosterGet(chat.account)) ?? []).first { $0.jid.lowercased() == chat.jid.lowercased() }
            var own = ((try? await api.nickGet(chat.account, jid: chat.jid)) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if own.isEmpty, let card = try? await api.vcardFetch(chat.account, jid: chat.jid) {
                own = [card.fullName, card.nickname].first { !$0.trimmingCharacters(in: .whitespaces).isEmpty } ?? ""
            }
            var asksUs = false
            if let runtime = try? env.xmppRuntime(), let account = try? BareJID(chat.account), let peer = try? BareJID(chat.jid) {
                asksUs = await runtime.subscriptionRequests(for: account)[peer] != nil
            }
            let presence = try? await api.presenceGet(chat.account, jid: chat.jid)
            return ContactDetails(
                inRoster: item != nil, rosterName: item?.name ?? "", ownName: own.isEmpty || own == header.title ? nil : own,
                subscription: Contact.subscription(item?.subscription ?? ""), requested: item?.ask == "subscribe",
                asksUs: asksUs, blocked: header.lock == .blocked, status: presence?.status.isEmpty == false ? presence?.status : nil
            )
        }

        return ChatDetailsClient(
            details: { chat in
                let header = await conversation.header(chat)
                let summary = await row(chat, isRoom: header.isRoom)
                var details = ChatDetails(header: header, mute: summary.mute, notify: summary.notify)
                if header.isRoom, let service = try? room(chat) {
                    let state = await service.load()
                    details.room = RoomDetails(
                        description: state.info?.description ?? "", subject: state.subject, nick: state.me.nick,
                        canInvite: state.abilities.canInvite, canChangeSubject: state.abilities.canChangeSubject
                    )
                } else if !header.isSelf {
                    details.contact = await contact(chat, header: header)
                }
                return details
            },
            changes: { chat in
                AsyncStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
                    let task = Task { @MainActor in
                        guard let runtime = try? env.xmppRuntime() else { return continuation.finish() }
                        for await event in await runtime.events() where event.account?.rawValue == chat.account {
                            if Self.concerns(event.kind, chat) { continuation.yield() }
                        }
                        continuation.finish()
                    }
                    continuation.onTermination = { _ in task.cancel() }
                }
            },
            rename: { chat, name in
                try await throwing { try await online(chat).rosterRename(chat.account, jid: chat.jid, name: name) }
            },
            requestSubscription: { chat in
                try await throwing { try await online(chat).rosterAdd(chat.account, jid: chat.jid) }
            },
            setSharing: { chat, shared in
                try await throwing {
                    let api = try await online(chat)
                    if shared {
                        await api.rosterApprove(chat.account, jid: chat.jid)
                        await api.rosterAdd(chat.account, jid: chat.jid)
                    } else {
                        await api.rosterDeny(chat.account, jid: chat.jid)
                    }
                    if let account = try? BareJID(chat.account), let peer = try? BareJID(chat.jid) {
                        await (try? env.xmppRuntime())?.forgetSubscriptionRequest(peer, account: account)
                    }
                }
            },
            removeContact: { chat in
                try await throwing { try await online(chat).rosterRemove(chat.account, jid: chat.jid) }
            },
            setBlocked: { chat, blocked in
                try await chatList.setBlocked(ChatSummary(id: chat, title: chat.jid), blocked)
            },
            mute: { chat, duration in await chatList.mute(await row(chat, isRoom: false), duration) },
            setNotify: { chat, level in await chatList.setNotify(await row(chat, isRoom: false), level) },
            setEncrypted: { chat, on in await conversation.setEncrypted(chat, on) },
            setSubject: { chat, subject in
                try await throwing { try await online(chat).mucSetSubject(chat.account, jid: chat.jid, subject: subject) }
            },
            setNick: { chat, nick in
                try await throwing { try await online(chat).bookmarksNick(chat.account, jid: chat.jid, nick: nick) }
            },
            invite: { chat, jids in
                guard let service = try? room(chat) else { return [:] }
                let state = await service.load()
                // Only an admin or owner may name members; anyone else's invite to a
                // members-only room is admitted by the room itself.
                return await service.invite(jids, membersOnly: (state.info?.membersOnly ?? true) && state.me.isAdminOrOwner)
            },
            leave: { chat in await chatList.leave(await row(chat, isRoom: true)) },
            removeRoom: { chat in
                guard let service = try? room(chat) else { return }
                let subscribed = (try? await service.api.mucsubSubscribed(chat.account, jid: chat.jid)) == true
                await service.remove(unsubscribe: subscribed, clearHistory: true)
            }
        )
    }

    /// Whether an event may change what the page shows.
    private static func concerns(_ kind: XMPPEventKind, _ chat: ChatID) -> Bool {
        let jid = chat.jid.lowercased()
        func same(_ other: String) -> Bool {
            let bare = ChatEntry.stripJoin(String(other.split(separator: "/", maxSplits: 1).first ?? "")).lowercased()
            return bare.isEmpty || bare == jid
        }
        switch kind {
        case .connectionState, .blockingChanged, .vcardUpdate: return true
        case .rosterChanged(_, let other), .presenceChanged(let other), .nickChanged(let other), .rosterSubscribe(let other, _, _, _, _): return same(other)
        case .chatListItem(let entry): return same(entry.jid)
        case .notifySettings(let other, _, _, _), .omemoEnabled(let other, _), .omemoTrustList(let other, _): return same(other)
        case .room(let event): return event.room.lowercased() == jid
        default: return false
        }
    }
}
