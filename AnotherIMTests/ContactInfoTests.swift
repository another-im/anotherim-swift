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
}
