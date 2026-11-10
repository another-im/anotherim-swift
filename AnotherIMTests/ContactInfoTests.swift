import Foundation
import XCTest
@testable import AnotherIM

/// The contact page after anotherim-js contact-info.ts: which facts it
/// lists from a vCard, its one line about encryption, the header's last
/// seen, and the model over `vcard fetch` and the chat row's mute.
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
        let fields = ContactProfileField.fields(card: card, nick: nil, shownName: "x", resources: ["phone", "", "laptop"])
        XCTAssertEqual(fields.map(\.kind), [.email, .email, .phone, .organisation, .title, .website, .onlineOn])
        XCTAssertEqual(fields.first { $0.kind == .organisation }?.value, "Org, Unit")
        XCTAssertEqual(fields.first { $0.kind == .onlineOn }?.value, "phone, laptop")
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

    func testTheEncryptionLine() {
        XCTAssertNil(ContactEncryptionSummary.text(enabled: nil, devices: []))
        XCTAssertEqual(ContactEncryptionSummary.text(enabled: false, devices: [device(1, .trusted)]), "Not encrypted")
        XCTAssertEqual(ContactEncryptionSummary.text(enabled: true, devices: []), "Encrypted · no keys yet")
        XCTAssertEqual(ContactEncryptionSummary.text(enabled: true, devices: [device(1, .trusted)]), "Encrypted · 1 device")
        let three = [device(1, .trusted), device(2, .undecided), device(3, .untrusted), device(4, .undecided, active: false)]
        XCTAssertEqual(ContactEncryptionSummary.text(enabled: true, devices: three), "Encrypted · 3 devices, 1 not verified")
        let changed = [device(1, .compromised(newFingerprint: "cd")), device(2, .undecided), device(3, .undecided)]
        XCTAssertEqual(ContactEncryptionSummary.text(enabled: true, devices: changed), "Encrypted · 3 devices, 2 not verified, 1 key changed")
        XCTAssertEqual(
            ContactEncryptionSummary.text(enabled: true, devices: [device(1, .compromised(newFingerprint: "")), device(2, .compromised(newFingerprint: ""))]),
            "Encrypted · 2 devices, 2 keys changed"
        )
    }

    func testTheEncryptionLineWarnsOfAChangedKeyOrNoKeys() {
        XCTAssertFalse(ContactEncryptionSummary.needsAttention(enabled: true, devices: [device(1, .undecided)]))
        XCTAssertFalse(ContactEncryptionSummary.needsAttention(enabled: false, devices: []))
        XCTAssertTrue(ContactEncryptionSummary.needsAttention(enabled: true, devices: []))
        XCTAssertTrue(ContactEncryptionSummary.needsAttention(enabled: true, devices: [device(1, .compromised(newFingerprint: ""))]))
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

    func testTheChatRowsPresenceReachesTheLine() async throws {
        let (model, transport) = try await connectedModel(subscription: "both")
        transport.emit("chatlist", "Item", ["acc": "me@example.org", "item": ["jid": "lena@example.org", "presence": "dnd", "status": "🎻 Practising"]])
        await waitUntil { await MainActor.run { model.peerPresence.line.text == "🎻 Practising" } }
        model.stop()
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
