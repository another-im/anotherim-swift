import AnotherFormat
import AnotherModels
import Foundation

extension ChatDetailsClient {
    /// The details page over the backend. The header is the conversation's
    /// (one reading of presence, members, blocking and OMEMO for both), the
    /// mute and the room's leave the chat list's; the roster and the room's
    /// own state are read here, the room through `RoomService` as the old
    /// group page did.
    @MainActor
    // swiftlint:disable:next function_body_length
    static func live(_ env: AppEnvironment, conversation: ConversationClient, chatList: ChatListClient) -> ChatDetailsClient {
        let commandForms = ShownCommandStages()
        func api() throws -> TackyAPI { try env.api() }

        /// The API, when the account is online: a roster write sent offline goes nowhere.
        func online(_ chat: ChatID) async throws -> TackyAPI {
            let runtime = try env.xmppRuntime()
            guard let account = try? BareJID(chat.account), await runtime.state(for: account).permitsOnlineActions else {
                throw XMPPError.offline
            }
            return runtime.api
        }

        func throwing<T>(_ body: () async throws -> T) async throws -> T {
            do { return try await body() } catch { throw XMPPError.from(error) }
        }

        /// The settings forms read, for the submission of their answers.
        let forms = RoomForms()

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
                asksUs: asksUs, preApproved: item?.approved == true, blocked: header.lock == .blocked, status: presence?.status.isEmpty == false ? presence?.status : nil
            )
        }

        return ChatDetailsClient(
            details: { chat in
                let header = await conversation.header(chat)
                let summary = await row(chat, isRoom: header.isRoom)
                var details = ChatDetails(header: header, mute: summary.mute, notify: summary.notify)
                details.otherAccounts = env.accounts.count > 1
                if header.isRoom, let service = try? room(chat) {
                    details.room = await Self.room(service, account: chat.account)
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
            // The chat goes with them (#14): its history from this device, its row from the list.
            removeContact: { chat in
                try await throwing {
                    let api = try await online(chat)
                    await api.rosterRemove(chat.account, jid: chat.jid)
                    try await api.messageClearHistory(chat.account, chat: chat.jid)
                    await api.chatClose(chat.account, jid: chat.jid)
                }
            },
            setBlocked: { chat, blocked in
                try await chatList.setBlocked(ChatSummary(id: chat, title: chat.jid), blocked)
            },
            mute: { chat, duration in await chatList.mute(await row(chat, isRoom: false), duration) },
            setNotify: { chat, level in await chatList.setNotify(await row(chat, isRoom: false), level) },
            // The conversation hears of it through `omemo Enabled`; the server's refusal is said here.
            setEncrypted: { chat, on in
                try await throwing { _ = try await api().omemoSetEnabledChecked(chat.account, jid: chat.jid, enabled: on) }
            },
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
            },
            perform: { chat, action, nick, jid, reason in
                guard let action = OccupantAction(rawValue: action.rawValue) else { return }
                try await throwing { try await room(chat).perform(action, nick: nick, jid: jid, reason: reason) }
            },
            unban: { chat, jid in
                try await throwing { try await room(chat).unban(jid) }
            },
            roomForm: { chat in
                let form: DataForm
                do { form = try await api().mucConfigGet(chat.account, jid: chat.jid) } catch { throw XMPPError.from(error) }
                forms.kept[chat] = form
                return AnotherFormat.DataForm(title: form.title, instructions: form.instructions, fields: form.fields.map { field in
                    FormField(
                        variable: field.variable, kind: FormField.Kind(field.type), label: field.label, description: field.description,
                        required: field.required, values: field.values, options: field.options.map { FormField.Option(label: $0.label, value: $0.value) }
                    )
                })
            },
            saveRoomForm: { chat, answers in
                guard let form = forms.kept[chat] else { return }
                let original = Dictionary(form.fields.map { ($0.variable, $0.values) }, uniquingKeysWith: { first, _ in first })
                let submission = RoomConfigForm.submission(from: form, values: answers.filter { original[$0.key] != $0.value })
                try await throwing { try await api().mucSetConfig(chat.account, jid: chat.jid, form: submission.form) }
                forms.kept[chat] = nil
            },
            setRoomAvatar: { chat, image in
                let png = image.flatMap { AvatarService.encode($0, edge: 512) }
                if image != nil, png == nil { throw XMPPError.from(CocoaError(.fileReadCorruptFile)) }
                try await throwing { try await api().mucSetAvatar(chat.account, jid: chat.jid, data: png) }
            },
            destroyRoom: { chat, reason in
                try await throwing { try await room(chat).destroy(reason: reason.isEmpty ? nil : reason) }
            },
            cancelRequest: { chat in
                try await throwing { try await online(chat).backend.notify(TackyWire.Roster.unsubscribe(acc: chat.account, jid: chat.jid)) }
            },
            refreshAvatar: { chat in
                await (try? api())?.backend.tell(TackyWire.Avatar.refresh(acc: chat.account, jid: chat.jid))
            },
            groupCall: conversation.groupCall,
            reportSpam: conversation.reportSpam,
            setEphemeral: { chat, seconds in
                let jid = await row(chat, isRoom: false).isRoom ? "\(chat.jid)?join" : chat.jid
                try await throwing { _ = try await api().backend.request(TackyWire.Ephemeral.setTimer(acc: chat.account, jid: jid, seconds: seconds)) }
            },
            commands: { chat in
                let listed = (try? await api().backend.call(TackyWire.Adhoc.list(acc: chat.account, jid: chat.jid))) ?? []
                return listed.compactMap { item in
                    guard let node = item["node"]?.stringValue, !node.isEmpty else { return nil }
                    let name = item["name"]?.stringValue ?? ""
                    return BotCommand(node: node, name: name.isEmpty ? node : name)
                }
            },
            runCommand: { chat, node, stage, action, answers in
                try await throwing {
                    // The form as the stage showed it goes back with the answers (a session's own).
                    let shown = stage.flatMap { commandForms.forms[$0.session] }
                    var values = TackyArgs()
                    let multi = Set((shown?.form?.fields ?? []).filter { ["list-multi", "jid-multi", "text-multi"].contains($0.type) }.compactMap(\.var))
                    for (variable, list) in answers {
                        values[variable] = multi.contains(variable) ? .array(list.map(JSONValue.string)) : .string(list.first ?? "")
                    }
                    let next = try await api().backend.call(TackyWire.Adhoc.execute(
                        acc: chat.account, jid: chat.jid, node: node, action: action, form: shown?.form?.raw.objectValue,
                        sessionid: stage?.session, values: shown?.form == nil || action == "cancel" ? nil : values
                    ))
                    let session = next.raw["sessionid"].stringValue
                    commandForms.forms[session] = next
                    let status = next.raw["status"].stringValue
                    return CommandStage(
                        session: session, form: next.form.map { AnotherFormat.DataForm($0, media: next.media ?? [:]) },
                        notes: (next.notes ?? []).compactMap { $0["body"]?.stringValue ?? $0["text"]?.stringValue },
                        actions: next.actions ?? [], done: status == "completed" || status == "canceled"
                    )
                }
            }
        )
    }

    /// A room's page: what we may do there and to whom, from the room's own
    /// state; the member list for a
    /// members-only room or when we run it, the ban list when we may see it.
    private static func room(_ service: RoomService, account: String) async -> RoomDetails {
        let state = await service.load()
        let abilities = state.abilities
        var actions: [String: [MemberAction]] = [:]
        for occupant in state.occupants.values {
            actions[occupant.nick] = OccupantAction.available(for: occupant, me: state.me).compactMap { MemberAction(rawValue: $0.rawValue) }
        }
        var absent: [AbsentMember] = []
        if state.info?.membersOnly == true || state.me.isAdminOrOwner, let members = await service.members() {
            let present = Set(state.occupants.values.compactMap { $0.jid.map { String($0.split(separator: "/").first ?? "").lowercased() } })
            absent = members.filter { !present.contains($0.jid.lowercased()) && $0.jid.lowercased() != account.lowercased() }.map { member in
                AbsentMember(
                    jid: member.jid, nick: member.nick.flatMap { $0.isEmpty ? nil : $0 }, rank: Occupant.Rank(role: "", affiliation: member.affiliation),
                    actions: OccupantAction.available(forMember: member, me: state.me, myJID: account).compactMap { MemberAction(rawValue: $0.rawValue) }
                )
            }
            .sorted { ($0.rank, $0.jid) < ($1.rank, $1.jid) }
        }
        let banned = abilities.canSeeBanList ? (try? await service.outcasts())?.map(\.jid) : nil
        return RoomDetails(
            description: state.info?.description ?? "", subject: state.subject, nick: state.me.nick,
            canInvite: abilities.canInvite, canChangeSubject: abilities.canChangeSubject, canConfigure: abilities.canConfigure,
            canSetAvatar: abilities.canSetAvatar, canDestroy: abilities.canDestroy, actions: actions, absent: absent, banned: banned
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

@MainActor
private final class RoomForms {
    var kept: [ChatID: DataForm] = [:]
}

/// Block them and report them as spam (XEP-0377, `blocking report`); where
/// the server takes no reports the backend only blocks, and that is said (#21).
/// ponytail: no message ids go with the report; add the stranger's last ones if servers ask.
@MainActor
func reportAsSpam(_ env: AppEnvironment, _ chat: ChatID) async throws {
    let answer: String
    do {
        answer = try await env.api().backend.request(TackyWire.Blocking.report(acc: chat.account, jid: chat.jid, reason: .spam)).stringValue
    } catch {
        throw XMPPError.from(error)
    }
    if answer == "blocked" {
        throw XMPPError(.unsupported, String(localized: "Blocked, but your server does not accept spam reports, so none was sent."))
    }
}

/// Each running command's last stage as shown, by session: the next move sends its form back.
@MainActor
private final class ShownCommandStages {
    var forms: [String: TackyTypes.AdhocStage] = [:]
}
