import Foundation
import XCTest
@testable import AnotherIM

/// The contact page after anotherim-js contact-info.ts: which facts it
/// lists from a vCard, its devices and the time where they are, the OMEMO
/// keys window's words, the header's last seen, and the model over `vcard
/// fetch` and the chat row's mute.
@MainActor
final class ContactInfoTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    // MARK: Facts

    func testOnlyTheFieldsTheCardHasAreListed() {
        var card = ContactCard()
        card.fullName = "Lena Kask"
        card.emails = ["lena@example.org"]
        card.org = "Tcl meetup"
        let fields = ContactProfileField.fields(card: card, nick: nil, shownName: "Lena Ots")
        XCTAssertEqual(fields.map(\.kind), [.fullName, .email, .organisation])
        XCTAssertEqual(fields.map(\.value), ["Lena Kask", "lena@example.org", "Tcl meetup"])
        XCTAssertTrue(ContactProfileField.fields(card: nil, nick: nil, shownName: "x").isEmpty)
    }

    func testTheNameInTheHeaderIsNotSaidTwice() {
        var card = ContactCard()
        card.fullName = "Lena Ots"
        card.nickname = "lena"
        let fields = ContactProfileField.fields(card: card, nick: "someone else", shownName: "Lena Ots")
        XCTAssertEqual(fields, [ContactProfileField(kind: .nickname, value: "lena")])
    }

    func testTheirNickStandsInForACardWithoutOne() {
        let fields = ContactProfileField.fields(card: nil, nick: " Lenny ", shownName: "Lena")
        XCTAssertEqual(fields, [ContactProfileField(kind: .nickname, value: "Lenny")])
    }

    func testEveryEmailAndPhoneAndTheJoinedOnes() {
        var card = ContactCard()
        card.emails = ["a@example.org", "b@example.org"]
        card.phones = ["+372 555 1234"]
        card.org = "Org"
        card.orgUnit = "Unit"
        card.title = "Engineer"
        card.url = "example.org"
        let fields = ContactProfileField.fields(card: card, nick: nil, shownName: "x")
        XCTAssertEqual(fields.map(\.kind), [.email, .email, .phone, .organisation, .title, .website])
        XCTAssertEqual(fields.first { $0.kind == .organisation }?.value, "Org, Unit")
        XCTAssertEqual(Set(fields.map(\.id)).count, fields.count)
        XCTAssertEqual(fields.first { $0.kind == .phone }?.link, URL(string: "tel:+3725551234"))
        XCTAssertEqual(fields.first { $0.kind == .website }?.link, URL(string: "https://example.org"))
        XCTAssertEqual(fields[0].link, URL(string: "mailto:a@example.org"))
    }

    func testTheCardIsReadFromTheWire() {
        let card = ContactCard(TackyTypes.VcardCard(email: [" a@example.org ", ""], fn: "  Lena ", tel: ["1"]))
        XCTAssertEqual(card.fullName, "Lena")
        XCTAssertEqual(card.emails, ["a@example.org"])
        XCTAssertEqual(card.phones, ["1"])
    }

    // MARK: Encryption

    private func device(_ id: Int, _ trust: OMEMOTrustState, active: Bool = true) -> OMEMODevice {
        OMEMODevice(id: id, fingerprint: "ab", label: "", active: active, trust: trust)
    }

    func testATrustLevelIsVerifiedAcceptedOrRefused() {
        XCTAssertEqual(device(1, .trusted).level, .verified)
        let blind = OMEMODevice(id: 2, fingerprint: "ab", label: "", active: true, trust: .trusted, verified: false)
        XCTAssertEqual(blind.level, .accepted)
        XCTAssertEqual(blind.trustWord, "Accepted")
        XCTAssertEqual(blind.shieldSymbol, "shield")
        XCTAssertEqual(device(3, .untrusted).level, .untrusted)
        XCTAssertNil(device(4, .undecided).level)
        XCTAssertEqual(device(4, .undecided).trustWord, "Undecided")
        XCTAssertTrue(device(4, .undecided).hasTrustMenu)
        XCTAssertFalse(device(5, .compromised(newFingerprint: "cd")).hasTrustMenu)
        XCTAssertFalse(device(6, .undecided, active: false).hasTrustMenu)
        XCTAssertEqual(device(6, .undecided, active: false).trustWord, "Unused")
    }

    func testAKeyRowSaysItsVersionsAndWhenSeen() {
        let both = OMEMODevice(id: 1, fingerprint: "ab", label: "", active: true, trust: .undecided, profiles: ["v2", "legacy"])
        XCTAssertEqual(both.modeWord, "Both")
        XCTAssertEqual(OMEMODevice(id: 1, fingerprint: "ab", label: "", active: true, trust: .undecided, profiles: ["legacy"]).modeWord, "OMEMO 0.3 (axolotl)")
        XCTAssertNil(device(1, .trusted).modeWord)
        XCTAssertEqual(device(1, .trusted).seenText(now: now), "Not seen yet")
        let recent = OMEMODevice(id: 1, fingerprint: "ab", label: "", active: true, trust: .trusted, lastActive: now.addingTimeInterval(-600))
        XCTAssertEqual(recent.seenText(now: now), "Last seen within the hour")
        let hours = OMEMODevice(id: 1, fingerprint: "ab", label: "", active: true, trust: .trusted, lastActive: now.addingTimeInterval(-5 * 3600))
        XCTAssertEqual(hours.seenText(now: now), "Last seen 5 hours ago")
    }

    func testAScannedCodeVerifiesTheMatchingKeysOnly() {
        let devices = [
            OMEMODevice(id: 11, fingerprint: "AABB CCDD", label: "", active: true, trust: .undecided),
            OMEMODevice(id: 12, fingerprint: "eeff", label: "", active: true, trust: .undecided)
        ]
        let code = OMEMOKeyCode.uri(jid: "lena@example.org", device: 11, fingerprint: "aabbccdd")
        XCTAssertEqual(code, "xmpp:lena@example.org?omemo-sid-11=aabbccdd")
        XCTAssertEqual(OMEMOKeyCode.matches(code, contact: "lena@example.org", devices: devices)?.map(\.id), [11])
        XCTAssertNil(OMEMOKeyCode.matches(code, contact: "ben@example.org", devices: devices))
        XCTAssertEqual(OMEMOKeyCode.matches("xmpp:lena@example.org?omemo-sid-12=0000", contact: "lena@example.org", devices: devices)?.count, 0)
        XCTAssertEqual(OMEMOKeyCode.matches("hello", contact: "lena@example.org", devices: devices)?.count, 0)
    }

    // MARK: The keys' way in

    func testOnAPhoneTheKeysReplaceTheContactsModal() {
        XCTAssertEqual(EncryptionRoute.from(inModal: true, isWideWindow: false), .replacingModal)
        XCTAssertEqual(EncryptionRoute.from(inModal: false, isWideWindow: false), .overWindow)
        XCTAssertEqual(EncryptionRoute.from(inModal: true, isWideWindow: true), .overWindow)
        XCTAssertEqual(EncryptionRoute.from(inModal: false, isWideWindow: true), .overWindow)
    }

    // MARK: Devices and their time

    func testADeviceLineNamesItsClientAndWhenItWasUsed() {
        let phone = ContactDevice(resource: "Conversations.x1y2", form: "phone", client: "Conversations", idleSince: 0)
        XCTAssertEqual(phone.name, "Conversations")
        XCTAssertEqual(phone.tag, "x1y2")
        XCTAssertEqual(phone.systemImage, "iphone")
        XCTAssertNil(phone.seenText(now: now))
        let idle = Int64(now.addingTimeInterval(-4 * 3600).timeIntervalSince1970 * 1_000_000)
        let desk = ContactDevice(resource: "laptop", form: "pc", client: "", idleSince: idle)
        XCTAssertEqual(desk.name, "laptop")
        XCTAssertNil(desk.tag)
        XCTAssertEqual(desk.systemImage, "desktopcomputer")
        XCTAssertEqual(desk.seenText(now: now), "was seen 4 hours ago")
        XCTAssertEqual([desk, phone].sorted(by: ContactDevice.byUse).map(\.resource), ["Conversations.x1y2", "laptop"])
    }

    func testTheLocalTimeIsTheirZonesAndClocks() {
        XCTAssertEqual(ContactLocalTime.seconds(tzo: "Z"), 0)
        XCTAssertEqual(ContactLocalTime.seconds(tzo: "+03:00"), 10800)
        XCTAssertEqual(ContactLocalTime.seconds(tzo: "-05:30"), -19800)
        XCTAssertNil(ContactLocalTime.seconds(tzo: "03:00"))
        let reply = TackyTypes.CapsTimeReply(offsetMs: 60000, tzo: "+02:00", utc: "2027-01-15T08:00:00Z")
        let time = ContactLocalTime(reply)
        XCTAssertEqual(time?.zoneOffset, 7200)
        XCTAssertEqual(time?.clockOffset, 60)
        XCTAssertNotNil(time?.text(now: now).range(of: "there"))
    }

    // MARK: The header's line

    func testAnOfflineStateTakesTheLastSeenThisPageAsked() {
        let offline = PersonLine(kind: .state, text: "Not available", tone: "offline")
        XCTAssertEqual(ContactInfoViewModel.headerLine(offline, lastSeen: nil, now: now), offline)
        XCTAssertEqual(
            ContactInfoViewModel.headerLine(offline, lastSeen: now.addingTimeInterval(-3 * 3600), now: now),
            PersonLine(kind: .seen, text: "Last seen 3 hours ago", tone: "offline")
        )
        let weekAgo = now.addingTimeInterval(-7 * 86400)
        XCTAssertEqual(ContactInfoViewModel.headerLine(offline, lastSeen: weekAgo, now: now).text, PersonLine.lastSeen(date: weekAgo))
        // Their mood, or an online state, is left alone.
        let mood = PersonLine(kind: .status, text: "🌲 counting down", tone: "offline")
        XCTAssertEqual(ContactInfoViewModel.headerLine(mood, lastSeen: weekAgo, now: now), mood)
        let online = PersonLine(kind: .state, text: "Online", tone: "available")
        XCTAssertEqual(ContactInfoViewModel.headerLine(online, lastSeen: weekAgo, now: now), online)
    }

    // MARK: The model

    func testTheModelReadsTheWholeCardAndFollowsTheMute() async throws {
        let transport = FakeTransport()
        let env = AppEnvironment.makeForTesting(transport: transport)
        try await env.xmppRuntime().start()
        transport.answerRequests { frame in
            switch (frame.module, frame.method) {
            case ("vcard", "fetch"):
                return ["fn": "Lena Kask", "nickname": "lena", "email": ["lena@example.org"], "org": "Tcl meetup"]

            case ("roster", "get"):
                return [["jid": "lena@example.org", "name": "Lena Ots", "subscription": "both"]]

            default:
                return .null
            }
        }
        let model = ContactInfoViewModel(
            appEnv: env,
            owner: try BareJID("me@example.org"),
            peerJID: try BareJID("lena@example.org")
        )
        Task { await model.activate() }
        await waitUntil { await MainActor.run { model.card != nil && model.isInRoster } }
        XCTAssertEqual(model.displayName, "Lena Ots")
        XCTAssertEqual(model.profileFields.map(\.kind), [.fullName, .nickname, .email, .organisation])
        XCTAssertNotNil(model.omemo)
        XCTAssertFalse(model.isMuted)

        transport.emit("chatlist", "Item", ["acc": "me@example.org", "item": ["jid": "lena@example.org", "muted": true]])
        await waitUntil { await MainActor.run { model.isMuted } }
        model.stop()
    }

    /// A page over a connected account whose roster holds Lena with
    /// `subscription`; `presence get` answers `show` as it stands.
    private func connectedModel(
        subscription: String,
        show: Locked<String> = Locked("offline"),
        lastSeen: Locked<Int> = Locked(0)
    ) async throws -> (ContactInfoViewModel, FakeTransport) {
        let transport = FakeTransport()
        let env = AppEnvironment.makeForTesting(transport: transport)
        let runtime = try env.xmppRuntime()
        try await runtime.start()
        transport.answerRequests { frame in
            switch (frame.module, frame.method) {
            case ("roster", "get"):
                return [["jid": "lena@example.org", "name": "Lena", "subscription": .string(subscription), "groups": ["Tcl"]]]

            case ("presence", "get"):
                return ["show": .string(show.value), "status": "", "priority": 0, "idle_since": 0]

            case ("roster", "last_activity"):
                return ["seconds": .number(Double(lastSeen.value)), "status": ""]

            default:
                return .null
            }
        }
        let owner = try BareJID("me@example.org")
        transport.emit("conn", "State", ["acc": "me@example.org", "state": "connected"])
        await waitUntil { await runtime.state(for: owner) == .ready }
        let model = ContactInfoViewModel(appEnv: env, owner: owner, peerJID: try BareJID("lena@example.org"))
        await model.activate()
        return (model, transport)
    }

    func testAskingToSeeTheirStatusLeavesTheirItemAlone() async throws {
        let (model, transport) = try await connectedModel(subscription: "from")
        XCTAssertTrue(model.isInRoster)
        await model.requestSubscription()
        XCTAssertEqual(transport.last("roster", "subscribe")?.args, ["acc": "me@example.org", "jid": "lena@example.org"])
        XCTAssertNil(transport.last("roster", "add"), "their groups and name are not written again")
        model.stop()
    }

    /// Accepting a request is one action (the user's report of 2026-11-18):
    /// `roster approve` alone, which asks back by itself (libtacky 1.2.23);
    /// no `roster add` beside it to ask a second time.
    func testAcceptingTheirRequestIsApproveAlone() async throws {
        let (model, transport) = try await connectedModel(subscription: "none")
        transport.emit("roster", "Subscribe", [
            "acc": "me@example.org", "jid": "lena@example.org", "type": "subscribe",
            "nick": "", "status": "", "preauth": false
        ])
        await waitUntil { await MainActor.run { model.hasIncomingRequest } }
        transport.clear()
        await model.approveSubscription()
        XCTAssertEqual(transport.sent.map { "\($0.module) \($0.method)" }, ["roster approve"])
        XCTAssertEqual(transport.last("roster", "approve")?.args, ["acc": "me@example.org", "jid": "lena@example.org"])
        XCTAssertFalse(model.hasIncomingRequest)
        model.stop()
    }

    /// A request libtacky answered itself (we asked first: `preauth`, reason
    /// `asked`) is no question on the page.
    func testARequestAnsweredUnaskedIsNoQuestion() async throws {
        let (model, transport) = try await connectedModel(subscription: "to")
        transport.emit("roster", "Subscribe", [
            "acc": "me@example.org", "jid": "lena@example.org", "type": "subscribe",
            "nick": "", "status": "", "preauth": true, "reason": "asked"
        ])
        transport.emit("chatlist", "Item", ["acc": "me@example.org", "item": ["jid": "lena@example.org", "muted": true]])
        await waitUntil { await MainActor.run { model.isMuted } }
        XCTAssertFalse(model.hasIncomingRequest)
        model.stop()
    }

    /// Someone not in the roster: `approve` alone, the name they chose for
    /// themselves is not written as their item's.
    func testAcceptingAStrangerApprovesAndNamesNobody() async throws {
        let transport = FakeTransport()
        let env = AppEnvironment.makeForTesting(transport: transport)
        let runtime = try env.xmppRuntime()
        try await runtime.start()
        let owner = try BareJID("me@example.org")
        let lena = try BareJID("lena@example.org")
        await ContactsListViewModel.accept(runtime.api, owner: owner, jid: lena)
        XCTAssertEqual(transport.sent.map { "\($0.module) \($0.method)" }, ["roster approve"])
        XCTAssertTrue(transport.calls("roster", "item").isEmpty)
        XCTAssertTrue(transport.calls("roster", "add").isEmpty)
    }

    func testTheLastSeenIsAskedAgainAfterTheyWereOnline() async throws {
        let show = Locked("offline")
        let seconds = Locked(3 * 3600)
        let (model, transport) = try await connectedModel(subscription: "both", show: show, lastSeen: seconds)
        await waitUntil { await MainActor.run { model.lastSeen != nil } }
        XCTAssertEqual(transport.calls("roster", "last_activity").count, 1)

        show.value = "available"
        transport.emit("presence", "Changed", ["acc": "me@example.org", "jid": "lena@example.org/phone"])
        await waitUntil { await MainActor.run { model.lastSeen == nil } }

        show.value = "offline"
        seconds.value = 60
        transport.emit("presence", "Changed", ["acc": "me@example.org", "jid": "lena@example.org/phone"])
        await waitUntil { await MainActor.run { model.lastSeen.map { Date().timeIntervalSince($0) < 120 } ?? false } }
        XCTAssertEqual(transport.calls("roster", "last_activity").count, 2)
        model.stop()
    }

    /// the held chat row is there before any read, and an unanswered roster or presence holds no other read
    func testTheCallTileAndTheOtherReadsWaitForNoUnansweredOne() async throws {
        let transport = FakeTransport()
        let env = AppEnvironment.makeForTesting(transport: transport)
        let runtime = try env.xmppRuntime()
        try await runtime.start()
        transport.answerRequests { frame in
            switch (frame.module, frame.method) {
            case ("roster", "get"), ("presence", "get"):
                return nil

            case ("blocking", "supported"):
                return true

            default:
                return .null
            }
        }
        let owner = try BareJID("me@example.org")
        transport.emit("conn", "State", ["acc": "me@example.org", "state": "connected"])
        await waitUntil { await runtime.state(for: owner) == .ready }
        let held = ChatEntry(["jid": "lena@example.org", "source": "roster", "callable": true])
        env.heldChatRow = { _, jid in jid == "lena@example.org" ? held : nil }
        let model = ContactInfoViewModel(appEnv: env, owner: owner, peerJID: try BareJID("lena@example.org"))
        let loading = Task { await model.activate() }
        await waitUntil { await MainActor.run { model.callReach == .ready } }
        await waitUntil { !transport.calls("blocking", "list").isEmpty && !transport.calls("vcard", "fetch").isEmpty && !transport.calls("nick", "get").isEmpty }
        loading.cancel()
        model.stop()
    }

    func testTheChatRowsPresenceReachesTheLine() async throws {
        let (model, transport) = try await connectedModel(subscription: "both")
        transport.emit("chatlist", "Item", ["acc": "me@example.org", "item": ["jid": "lena@example.org", "presence": "dnd", "status": "🎻 Practising"]])
        await waitUntil { await MainActor.run { model.peerPresence.line.text == "🎻 Practising" } }
        model.stop()
    }
}

extension ContactInfoTests {
    func testTheKeysWindowSaysHowTheChatGoesOut() {
        XCTAssertEqual(OMEMOChatWords.title(nil), "Checking encryption…")
        let on = TackyTypes.OmemoChatState(enabled: true, explicit: false, jid: "a@b", legacyJids: [], peerSupports: "yes", profiles: [], reason: "default")
        XCTAssertEqual(OMEMOChatWords.title(on), "Encrypted with OMEMO")
        XCTAssertEqual(OMEMOChatWords.reason(on, name: "Lena", isOnline: true), "End-to-end encrypted")
        var off = on
        off.enabled = false
        off.reason = "peer_unsupported"
        XCTAssertEqual(OMEMOChatWords.title(off), "Not encrypted")
        XCTAssertEqual(OMEMOChatWords.reason(off, name: "Lena", isOnline: true), "Not encrypted: Lena doesn’t support OMEMO")
        var waiting = on
        waiting.unknownLists = ["v2"]
        let words = "End-to-end encrypted. Messages wait for Lena’s keys"
        XCTAssertEqual(OMEMOChatWords.reason(waiting, name: "Lena", isOnline: true), words)
        XCTAssertEqual(OMEMOChatWords.reason(waiting, name: "Lena", isOnline: false), "End-to-end encrypted", "offline every list is unknown")
        waiting.reason = "explicit"
        XCTAssertEqual(OMEMOChatWords.reason(waiting, name: "Lena", isOnline: true), words)
        waiting.unknownLists = []
        XCTAssertEqual(OMEMOChatWords.reason(waiting, name: "Lena", isOnline: true), "End-to-end encrypted, turned on by you")
        off.unknownLists = ["v2"]
        XCTAssertEqual(OMEMOChatWords.reason(off, name: "Lena", isOnline: true), "Not encrypted: Lena doesn’t support OMEMO")
        var unheard = on
        unheard.peerSupports = "unknown"
        unheard.unknownLists = ["v2", "legacy"]
        XCTAssertEqual(OMEMOChatWords.reason(unheard, name: "Lena", isOnline: true), "End-to-end encrypted. Fetching their keys")
        var pending = on
        pending.peerSupports = "unknown"
        pending.reason = "mode_pending"
        XCTAssertEqual(OMEMOChatWords.title(pending), "Checking encryption…")
        XCTAssertEqual(OMEMOChatWords.reason(pending, name: "Lena", isOnline: true), "")
    }

    func testTheKeysWindowReadsTheStateAgainWhenLibtackySaysItChanged() async throws {
        let transport = FakeTransport()
        let unknown = Locked<JSONValue>(["v2"])
        transport.answerRequests { frame in
            switch "\(frame.module) \(frame.method)" {
            case "account list": ["me@example.org"]
            case "account get": ["jid": "me@example.org", "enabled": true]
            case "omemo chat_state": ["jid": "lena@example.org", "enabled": true, "peer_supports": "yes", "reason": "default", "unknown_lists": unknown.value]
            default: .null
            }
        }
        let env = AppEnvironment.makeForTesting(transport: transport)
        try await env.xmppRuntime().start()
        let model = OMEMODevicesModel(env: env, owner: try BareJID("me@example.org"), peer: try BareJID("lena@example.org"))
        await model.attach()
        defer { model.detach() }
        XCTAssertEqual(model.chatState?.waitsForKeys, true)
        unknown.value = []
        transport.emit("omemo", "<ChatState>", ["acc": "me@example.org", "jid": "lena@example.org"])
        await waitUntil { await MainActor.run { model.chatState?.waitsForKeys == false } }
        XCTAssertEqual(model.chatState?.waitsForKeys, false)
    }
}

private final class Locked<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Value
    init(_ value: Value) { stored = value }
    var value: Value {
        get { lock.lock(); defer { lock.unlock() }; return stored }
        set { lock.lock(); stored = newValue; lock.unlock() }
    }
}
