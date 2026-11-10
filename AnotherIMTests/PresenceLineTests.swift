import Foundation
import XCTest
@testable import AnotherIM

/// The 1:1 header's line under the name, as anotherim-js words it
/// (state/idle.ts `personLine`, state/last-activity.ts `gatewaySeen`), the
/// line's model over the chat's events, and the wrappers of libtacky's
/// `status` module and our own presence.
@MainActor
final class PresenceLineTests: XCTestCase {
    private let account = "me@example.org"
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    /// An idle stamp `seconds` before `now`, in microseconds.
    private func idle(_ seconds: TimeInterval) -> Int64 {
        Int64((now.timeIntervalSince1970 - seconds) * 1_000_000)
    }

    private func line(_ show: String, status: String = "", idleFor seconds: TimeInterval? = nil, engaged: Bool = false) -> PersonLine {
        PersonLine.make(show: show, status: status, idleSince: seconds.map(idle) ?? 0, now: now, engaged: engaged)
    }

    // MARK: Rules

    func testTheirStatusComesFirst() {
        XCTAssertEqual(line("available", status: "🌴 On holiday"), PersonLine(kind: .status, text: "🌴 On holiday", tone: "recent"))
        XCTAssertEqual(line("away", status: "  On the bus ", idleFor: 3 * 3600).text, "On the bus")
        XCTAssertEqual(line("dnd", status: "In a meeting").tone, "dnd")
        // A mood stands while they are offline: the words are theirs whatever the show.
        XCTAssertEqual(line("", status: "😴 Asleep").text, "😴 Asleep")
    }

    func testOnlineWithNoIdleTimeIsLastSeenRecently() {
        XCTAssertEqual(line("available"), PersonLine(kind: .seen, text: "Last seen recently", tone: "recent"))
        XCTAssertEqual(line("chat").text, "Last seen recently")
    }

    func testTheIdleTimeDecides() {
        XCTAssertEqual(line("available", idleFor: 60), PersonLine(kind: .state, text: "Online", tone: "available"))
        XCTAssertEqual(line("available", idleFor: 10 * 60), PersonLine(kind: .seen, text: "Last seen 10 minutes ago", tone: "away"))
        XCTAssertEqual(line("away", idleFor: 3 * 3600 + 120).text, "Last seen 3 hours ago")
        XCTAssertEqual(line("xa", idleFor: 3600).text, "Last seen 1 hour ago")
        XCTAssertEqual(PersonLine.seenAgo(30), "Last seen 1 minute ago", "a minute at least")
        let old = line("available", idleFor: 2 * 86400)
        XCTAssertEqual(old.tone, "xa")
        XCTAssertEqual(old.text, PersonLine.lastSeen(date: now.addingTimeInterval(-2 * 86400)))
        XCTAssertTrue(old.text.hasPrefix("Last seen "))
        XCTAssertFalse(old.text.hasSuffix("ago"))
    }

    func testTypingOrBeingInTheChatIsOnline() {
        XCTAssertEqual(line("available", engaged: true).text, "Online")
        XCTAssertEqual(line("away", idleFor: 3 * 3600, engaged: true).text, "Online")
        // Do not disturb and offline stay what they are.
        XCTAssertEqual(line("dnd", engaged: true).text, "Busy")
        XCTAssertEqual(line("", engaged: true).text, "Not available")
    }

    func testTheStateAlone() {
        XCTAssertEqual(line("dnd"), PersonLine(kind: .state, text: "Busy", tone: "dnd"))
        XCTAssertEqual(line(""), PersonLine(kind: .state, text: "Not available", tone: "offline"))
        XCTAssertEqual(line("offline").text, "Not available")
        // An away the presence says itself, with no idle time.
        XCTAssertEqual(line("away").text, "Not available")
    }

    func testAGatewaysContact() {
        let gone = { (show: String, status: String, idle: Int64, last: Date?) in
            PersonLine.gatewaySeen(show: show, status: status, idleSince: idle, behindGateway: true, lastActivity: last, now: self.now)
        }
        // Online by the gateway's word: Online, not the halfway "recently".
        XCTAssertEqual(gone("available", "", 0, nil), PersonLine.Gateway(text: "Online", show: "available"))
        XCTAssertNil(gone("available", "Hi there", 0, nil), "a status of their own is theirs")
        // Telegram's words, in ours.
        XCTAssertEqual(gone("away", "Last seen within a week", 0, nil), PersonLine.Gateway(text: "Last seen within a week", show: "away"))
        XCTAssertEqual(gone("xa", "last seen a long time ago.", 0, nil)?.text, "Last seen a long time ago")
        XCTAssertEqual(gone("away", "", 0, nil)?.text, "Last seen recently")
        // A time: from the idle stamp, an older gateway's UTC words, or XEP-0012.
        XCTAssertEqual(gone("away", "", idle(4 * 3600), nil)?.text, "Last seen 4 hours ago")
        XCTAssertEqual(gone("xa", "Last seen 2027-01-15 06:00 UTC", 0, nil)?.text, "Last seen 2 hours ago")
        XCTAssertEqual(gone("", "", 0, now.addingTimeInterval(-600))?.text, "Last seen 10 minutes ago")
        XCTAssertEqual(gone("", "", 0, now.addingTimeInterval(-600))?.show, "offline")
        XCTAssertNil(gone("", "", 0, nil), "nothing known: the ordinary line")
        XCTAssertNil(PersonLine.gatewaySeen(show: "away", status: "", idleSince: 0, behindGateway: false, now: now), "not behind a gateway")

        // The gateway's line takes the header's place.
        let drawn = PersonLine.make(show: "away", status: "Last seen within a week", idleSince: 0, now: now, gateway: gone("away", "Last seen within a week", 0, nil))
        XCTAssertEqual(drawn, PersonLine(kind: .seen, text: "Last seen within a week", tone: "away"))
    }

    func testAnOlderGatewaysTimeIsReadInUTC() throws {
        let utc = try XCTUnwrap(PersonLine.utcSeen("Last seen 2026-10-26 22:41 UTC"))
        XCTAssertEqual(utc, Date(timeIntervalSince1970: 1_793_054_460))
        XCTAssertNil(PersonLine.utcSeen("Last seen recently"))
    }

    // MARK: The model over events

    private func row(presence: String, status: String = "", idleSince: Int64 = 0) -> ChatEntry {
        ChatEntry(["jid": "ann@example.org", "kind": "chat", "presence": .string(presence), "status": .string(status), "idle_since": .number(Double(idleSince))])
    }

    func testTypingTakesOverAndGivesBack() async {
        let model = ChatPeerPresence(acc: account, jid: "ann@example.org", isSelf: false, entry: row(presence: "available", status: "🎧 Listening"))
        model.now = { self.now }
        model.typingLinger = .milliseconds(20)
        XCTAssertEqual(model.subtitle, "🎧 Listening")
        model.chatState("composing")
        XCTAssertEqual(model.subtitle, String(localized: .chatStatusComposing))
        model.chatState("paused")
        XCTAssertEqual(model.subtitle, String(localized: .chatStatusComposing), "a pause lingers (typing.ts LINGER_MS)")
        await waitUntil { await MainActor.run { !model.isTyping } }
        XCTAssertEqual(model.subtitle, "🎧 Listening")

        // No status: being in the chat makes them online; inactive ends that.
        model.apply(row(presence: "available"))
        XCTAssertEqual(model.subtitle, "Online")
        model.chatState("inactive")
        XCTAssertEqual(model.subtitle, "Last seen recently")
        model.chatState("active")
        XCTAssertEqual(model.subtitle, "Online")
        model.chatState("gone")
        XCTAssertNotEqual(model.subtitle, String(localized: .chatStatusInactive))
        XCTAssertNotEqual(model.subtitle, String(localized: .chatStatusActive))

        // A composing that lapsed.
        model.chatState("composing")
        model.typingLapsed()
        XCTAssertEqual(model.subtitle, "Online")
    }

    func testAComposingWithinTheLingerKeepsThemTypingAndTheirMessageEndsIt() async {
        let model = ChatPeerPresence(acc: account, jid: "ann@example.org", isSelf: false, entry: row(presence: "available"))
        model.typingLinger = .milliseconds(30)
        model.chatState("composing")
        model.chatState("active")
        model.chatState("composing")
        try? await Task.sleep(for: .milliseconds(60))
        XCTAssertTrue(model.isTyping, "the linger of the active was called off")
        model.chatState("paused")
        model.typingLapsed()
        XCTAssertFalse(model.isTyping, "their message: at once")
        model.chatState("composing")
        model.chatState("gone")
        XCTAssertFalse(model.isTyping)
    }

    func testStatusAndPresenceEventsMoveIt() {
        let model = ChatPeerPresence(acc: account, jid: "Ann@example.org", isSelf: false, entry: row(presence: "away", idleSince: idle(2 * 3600)))
        model.now = { self.now }
        model.apply(row(presence: "away", idleSince: idle(2 * 3600)))
        XCTAssertEqual(model.subtitle, "Last seen 2 hours ago")
        model.apply(TackyTypes.StatusChangedEvent(acc: account, emoji: "☕", jid: "ann@example.org", text: "Coffee"))
        XCTAssertEqual(model.subtitle, "☕ Coffee")
        model.apply(TackyTypes.StatusChangedEvent(acc: account, emoji: "", jid: "bob@example.org", text: "Other"))
        XCTAssertEqual(model.subtitle, "☕ Coffee", "another's status")
        model.apply(TackyTypes.StatusChangedEvent(acc: account, emoji: "", jid: "ann@example.org", text: ""))
        XCTAssertEqual(model.subtitle, "Last seen 2 hours ago")
        model.presenceChanged(jid: "", action: "clear")
        XCTAssertEqual(model.subtitle, "Not available")
    }

    func testTheChatWithOurselvesIsOurOwnLine() {
        let model = ChatPeerPresence(acc: account, jid: account, isSelf: true, entry: nil)
        XCTAssertEqual(model.subtitle, "Not available", "not connected")
        model.setConnected(true)
        XCTAssertEqual(model.subtitle, "Online")
        model.apply(TackyTypes.StatusChangedEvent(acc: account, emoji: "🏠", jid: account, text: "Home"))
        XCTAssertEqual(model.subtitle, "🏠 Home")
        model.apply(TackyTypes.PresenceOwnEvent(acc: account, show: "dnd"))
        model.apply(TackyTypes.StatusChangedEvent(acc: account, emoji: "", jid: account, text: ""))
        XCTAssertEqual(model.subtitle, "Busy")
    }

    func testOnlyThePeersAndOurOwnPresenceEventsAreQueued() throws {
        func event(_ module: String, _ name: String, _ args: TackyArgs) -> XMPPEvent {
            XMPPEvent(TackyEvent(module: module, name: name, args: .object(args.merging(["acc": .string(account)]) { $1 })))
        }
        let owner = try XCTUnwrap(try? BareJID(account))
        let wants = { ChatViewModel.wants($0, owner: owner, chatJID: "ann@example.org") }
        XCTAssertTrue(wants(event("presence", "Changed", ["jid": "ann@example.org/phone", "show": "away"])))
        XCTAssertTrue(wants(event("presence", "Changed", ["action": "clear"])))
        XCTAssertFalse(wants(event("presence", "Changed", ["jid": "bob@example.org"])))
        XCTAssertTrue(wants(event("status", "Changed", ["jid": "ann@example.org", "text": "x"])))
        XCTAssertTrue(wants(event("status", "Changed", ["jid": .string(account), "text": "x"])))
        XCTAssertFalse(wants(event("status", "Changed", ["jid": "bob@example.org", "text": "x"])))
        XCTAssertFalse(wants(event("presence", "Own", ["show": "away"])), "our show is the chat with ourselves'")
        XCTAssertTrue(ChatViewModel.wants(event("presence", "Own", ["show": "away"]), owner: owner, chatJID: account))

        // A room draws no peer line.
        let room = { ChatViewModel.wants($0, owner: owner, chatJID: RoomAddress.chat("team@conference.example.org")) }
        XCTAssertFalse(room(event("presence", "Changed", ["action": "clear"])))
        XCTAssertFalse(room(event("presence", "Own", ["show": "away"])))
        XCTAssertFalse(room(event("status", "Changed", ["jid": .string(account), "text": "x"])))
    }

    func testPresenceGetsOfflineShapeIsOffline() {
        // presencemod.tcl `Offline`, and what a stored resource looks like.
        XCTAssertFalse(TackyPresence(["show": "offline", "status": "", "priority": 0, "idle_since": 0, "client": [:]]).isOnline)
        XCTAssertFalse(TackyPresence(["status": "", "priority": 0]).isOnline, "no show is no presence")
        XCTAssertFalse(TackyPresence(["show": ""]).isOnline)
        XCTAssertFalse(TackyPresence(.null).isOnline)
        XCTAssertTrue(TackyPresence(["show": "available", "priority": 5]).isOnline)
        XCTAssertTrue(TackyPresence(["show": "dnd"]).isOnline)
    }

    func testAStrangersServerIsNotAskedWhetherItIsAGateway() async throws {
        let (backend, transport) = try await makeBackend()
        let api = TackyAPI(backend: backend)
        transport.answerRequests { frame in
            switch "\(frame.module) \(frame.method)" {
            case "search services": return []
            case "disco info": return ["identities": [["category": "gateway", "type": "telegram"]]]
            default: return .null
            }
        }
        let stranger = ChatEntry(["jid": "spam@spam.example", "kind": "chat", "subscription": "none"])
        let model = ChatPeerPresence(acc: account, jid: "spam@spam.example", isSelf: false, entry: stranger)
        model.start(api: api, connected: true)
        await settle()
        XCTAssertNil(transport.last("disco", "info"), "opening the chat to block them tells their server nothing")

        // Once we receive their presence it is asked.
        model.apply(ChatEntry(["jid": "spam@spam.example", "kind": "chat", "subscription": "both"]))
        await waitUntil { transport.last("disco", "info") != nil }
        XCTAssertEqual(transport.last("disco", "info")?.args["jid"], "spam.example")
        model.stop()
    }

    func testAGatewayTheServerListsIsNotAskedAndOneQuestionServesEveryAsker() async throws {
        let (backend, transport) = try await makeBackend()
        let api = TackyAPI(backend: backend)
        transport.answerRequests { frame in
            switch "\(frame.module) \(frame.method)" {
            case "search services": return [["jid": "telegram.example.org", "identities": [["category": "gateway", "type": "telegram"]]]]
            case "disco info": return ["identities": [["category": "gateway", "type": "matrix"]]]
            default: return .null
            }
        }
        let domains = GatewayDomains()
        let listed = await domains.kind(of: "123@telegram.example.org", acc: account, api: api)
        XCTAssertEqual(listed?.behind, true)
        XCTAssertNil(transport.last("disco", "info"), "the server's listing says it")

        let acc = account
        let first = Task { await domains.kind(of: "alice@matrix.example.net", acc: acc, api: api) }
        let second = Task { await domains.kind(of: "bob@matrix.example.net", acc: acc, api: api) }
        let answers = [await first.value, await second.value]
        XCTAssertEqual(answers.map { $0?.behind }, [true, true])
        XCTAssertEqual(transport.calls("disco", "info").count, 1, "asked once for both")
        XCTAssertEqual(transport.calls("search", "services").count, 1)
    }

    // MARK: Wire

    func testEventsAreDecoded() {
        let status = XMPPEvent(TackyEvent(module: "status", name: "Changed", args: ["acc": .string(account), "jid": "ann@example.org", "emoji": "🌴", "text": "Away", "source": "pep"]))
        guard case .statusChanged(let one) = status.kind else { return XCTFail("\(status.kind)") }
        XCTAssertEqual(one.jid, "ann@example.org")
        XCTAssertEqual(one.emoji, "🌴")
        XCTAssertEqual(one.text, "Away")
        XCTAssertEqual(one.source, "pep")
        let own = XMPPEvent(TackyEvent(module: "presence", name: "Own", args: ["acc": .string(account), "show": "away", "status": "🌴 Away"]))
        guard case .presenceOwn(let presence) = own.kind else { return XCTFail("\(own.kind)") }
        XCTAssertEqual(presence.show, "away")
        XCTAssertEqual(presence.status, "🌴 Away")
    }

    func testFrames() async throws {
        let (backend, transport) = try await makeBackend()
        let api = TackyAPI(backend: backend)
        transport.answerRequests { frame in
            frame.method == "get" ? ["jid": "ann@x", "emoji": "☕", "text": "Coffee", "source": "pep", "expires": 0] : ""
        }
        let one = try await api.statusGet(account, jid: "ann@x")
        XCTAssertEqual(ChatPeerPresence.joined(emoji: one.emoji, text: one.text), "☕ Coffee")
        XCTAssertEqual(transport.last("status", "get")?.args, ["acc": .string(account), "jid": "ann@x"])

        try await api.statusSet(account, emoji: "", text: "Busy day")
        XCTAssertEqual(transport.last("status", "set")?.args, ["acc": .string(account), "text": "Busy day"])
        try await api.statusClear(account)
        XCTAssertEqual(transport.last("status", "clear")?.args, ["acc": .string(account)])

        try await api.presenceSet(account, show: "away", ownStatus: "")
        XCTAssertEqual(transport.last("presence", "set")?.args, ["acc": .string(account), "show": "away", "follow_mood": 1])
        try await api.presenceSet(account, show: "dnd", ownStatus: "🚧 Busy")
        XCTAssertEqual(transport.last("presence", "set")?.args, ["acc": .string(account), "show": "dnd", "status": "🚧 Busy"])
    }

    func testSettingOurStatusPublishesTheMoodThenTheShow() async throws {
        let (backend, transport) = try await makeBackend()
        let api = TackyAPI(backend: backend)
        transport.answerRequests { _ in "" }
        let model = OwnStatusModel(acc: account, api: { api })
        let set = await model.set(show: "away", emoji: "🌴", text: " Holiday ")
        XCTAssertTrue(set)
        XCTAssertEqual(transport.sentMethods.suffix(2), ["status set", "presence set"])
        XCTAssertEqual(transport.last("status", "set")?.args, ["acc": .string(account), "emoji": "🌴", "text": "Holiday"])
        XCTAssertEqual(transport.last("presence", "set")?.args["follow_mood"], 1)
        XCTAssertEqual(model.line, "🌴 Holiday")

        // Cleared: an empty mood goes out only when one stood.
        let cleared = await model.set(show: "available", emoji: "", text: "")
        XCTAssertTrue(cleared)
        XCTAssertEqual(transport.sentMethods.suffix(2), ["status clear", "presence set"])
        XCTAssertEqual(model.line, "Online")
        _ = await model.set(show: "dnd", emoji: "", text: "")
        XCTAssertEqual(transport.calls("status", "clear").count, 1)
        XCTAssertEqual(model.line, String(localized: .contactInfoPresenceDoNotDisturb))
    }

    func testAServerWithoutPEPGetsTheLineAsThisDevicesStatus() async throws {
        let (backend, transport) = try await makeBackend()
        let api = TackyAPI(backend: backend)
        transport.onSend = { [weak transport] frame in
            guard let transport, let token = frame.token else { return }
            if frame.module == "status" {
                transport.fail(token, "feature-not-implemented")
            } else {
                transport.answer(token, "")
            }
        }
        let model = OwnStatusModel(acc: account, api: { api })
        let set = await model.set(show: "available", emoji: "🎧", text: "Music")
        XCTAssertTrue(set)
        XCTAssertEqual(transport.last("presence", "set")?.args, ["acc": .string(account), "show": "available", "status": "🎧 Music"])
    }

    func testOfflineNothingIsSetAndThatIsSaid() async throws {
        let (backend, transport) = try await makeBackend()
        let api = TackyAPI(backend: backend)
        transport.answerRequests { _ in "" }
        let model = OwnStatusModel(acc: account, api: { api }, isOnline: { false })
        let set = await model.set(show: "away", emoji: "", text: "Out")
        XCTAssertFalse(set)
        XCTAssertNotNil(model.errorMessage)
        XCTAssertEqual(model.text, "")
        XCTAssertTrue(transport.sentMethods.isEmpty, "no device-only status in place of the one status")
    }

    func testARefusedClearIsSaidWhileTheMoodStands() async throws {
        let (backend, transport) = try await makeBackend()
        let api = TackyAPI(backend: backend)
        transport.onSend = { [weak transport] frame in
            guard let transport, let token = frame.token else { return }
            switch "\(frame.module) \(frame.method)" {
            case "status clear": transport.fail(token, "forbidden")
            case "status get": transport.answer(token, ["jid": "me@example.org", "emoji": "", "text": "Busy day"])
            default: transport.answer(token, "")
            }
        }
        let model = OwnStatusModel(acc: account, api: { api })
        let set = await model.set(show: "available", emoji: "", text: "Busy day")
        XCTAssertTrue(set)
        let cleared = await model.set(show: "available", emoji: "", text: "")
        XCTAssertFalse(cleared)
        XCTAssertNotNil(model.errorMessage)
        XCTAssertEqual(model.text, "Busy day")
    }

    func testAClearWithoutPEPTakesBackThisDevicesLine() async throws {
        let (backend, transport) = try await makeBackend()
        let api = TackyAPI(backend: backend)
        transport.onSend = { [weak transport] frame in
            guard let transport, let token = frame.token else { return }
            switch frame.module {
            case "status" where frame.method == "get": transport.answer(token, ["jid": "me@example.org", "emoji": "", "text": ""])
            case "status": transport.fail(token, "feature-not-implemented")
            default: transport.answer(token, "")
            }
        }
        let model = OwnStatusModel(acc: account, api: { api })
        let set = await model.set(show: "available", emoji: "🎧", text: "Music")
        XCTAssertTrue(set)
        let cleared = await model.set(show: "available", emoji: "", text: "")
        XCTAssertTrue(cleared)
        XCTAssertNil(model.errorMessage)
        XCTAssertEqual(transport.last("presence", "set")?.args["follow_mood"], 1)
        XCTAssertFalse(model.hasStatus)
    }
}
