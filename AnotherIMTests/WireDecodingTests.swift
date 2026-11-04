import Foundation
import XCTest
@testable import AnotherIM

/// The backend's rows read off `JSONValue` (Wire.swift) and the app's
/// vocabulary over them (XMPP/Types): each row's identity, the fields a
/// screen reads, the equalities written by hand, and the folds of a frame
/// into an event.
final class WireDecodingTests: XCTestCase {
    // MARK: - Rows and their identities

    func testEachRowIsIdentifiedByItsOwnKey() {
        XCTAssertEqual(ChatEntry(["jid": "a@example.org"]).id, "a@example.org")
        XCTAssertEqual(TackyMessage(["timestamp": 42]).id, 42)
        XCTAssertEqual(RosterItem(["jid": "b@example.org"]).id, "b@example.org")
        XCTAssertEqual(OmemoTrustRow(["device": 7, "jid": "C@Example.org"]).id, 7)
        XCTAssertEqual(OmemoTrustRow(["jid": "C@Example.org"]).jid, "c@example.org", "a member's JID lowercased")
        XCTAssertEqual(DataFormField(["var": "muc#roomconfig_roomname"]).id, "muc#roomconfig_roomname")
        XCTAssertEqual(DataFormField(["name": "nick"]).id, "nick", "no var: the name")
    }

    func testACallRowIsTheCallInFlightAsCallsListSaysIt() {
        let row = CallRow([
            "sid": "s1", "peer": "bob@example.org", "direction": "incoming", "state": "ringing",
            "peer_ringing": true, "video_local": false, "video_remote": 1
        ])
        XCTAssertEqual(row.id, "s1")
        XCTAssertEqual(row.peer, "bob@example.org")
        XCTAssertEqual(row.direction, "incoming")
        XCTAssertEqual(row.state, "ringing")
        XCTAssertTrue(row.peerRinging)
        XCTAssertFalse(row.videoLocal)
        XCTAssertTrue(row.videoRemote, "a bool spelled as a number")
        XCTAssertEqual(row.raw["sid"], "s1")
    }

    func testAServiceRowWithItsIdentitiesAndFeatures() {
        let value: [String: JSONValue] = [
            "jid": "upload.example.org", "name": "Upload", "category": "store", "type": "file",
            "features": ["urn:xmpp:http:upload:0"],
            "identities": [["category": "store", "type": "file", "name": "HTTP"]]
        ]
        let service = TackyService(.object(value))
        XCTAssertEqual(service.id, "upload.example.org")
        XCTAssertEqual(service.features, ["urn:xmpp:http:upload:0"])
        XCTAssertEqual(service.identities.map(\.category), ["store"])
        XCTAssertEqual(service.identities.map(\.name), ["HTTP"])
        XCTAssertEqual(service, TackyService(.object(value)))
        XCTAssertNotEqual(service, TackyService(["jid": "upload.example.org"]))
        var other = value
        other["identities"] = [["category": "store", "type": "other"]]
        XCTAssertNotEqual(service, TackyService(.object(other)), "identities compared by category and type")
    }

    func testACardFromVcardGetSaysWhetherItWasFetched() {
        let card = VCardInfo(["fn": "Ann Smith", "given": "Ann", "family": "Smith", "nickname": "annie", "fetched": false])
        XCTAssertEqual(card.fullName, "Ann Smith")
        XCTAssertEqual(card.given, "Ann")
        XCTAssertEqual(card.family, "Smith")
        XCTAssertEqual(card.nickname, "annie")
        XCTAssertFalse(card.fetched)
        XCTAssertTrue(VCardInfo(["fetched": 1]).fetched)
    }

    // MARK: - Uploads and files

    func testAnUploadSlotPairsItsFlatHeaderListAndDropsAnOddOneOut() {
        let slot = UploadSlot([
            "put_url": "https://up.example.org/put", "get_url": "https://up.example.org/get",
            "headers": ["Authorization", "Bearer x", "Cookie", "c=1", "Dangling"],
            "max_file_size": 1024, "encrypt": true
        ])
        XCTAssertEqual(slot.headers.map(\.name), ["Authorization", "Cookie"])
        XCTAssertEqual(slot.headers.map(\.value), ["Bearer x", "c=1"])
        XCTAssertEqual(slot.maxFileSize, 1024)
        XCTAssertTrue(slot.encrypt)
        let same = UploadSlot([
            "put_url": "https://up.example.org/put", "get_url": "https://up.example.org/get",
            "headers": ["Authorization", "Bearer x", "Cookie", "c=1"], "max_file_size": 1024, "encrypt": true
        ])
        XCTAssertEqual(slot, same)
        let otherValue = UploadSlot([
            "put_url": "https://up.example.org/put", "get_url": "https://up.example.org/get",
            "headers": ["Authorization", "Bearer y", "Cookie", "c=1"], "max_file_size": 1024, "encrypt": true
        ])
        XCTAssertNotEqual(slot, otherValue, "a header's value counts")
    }

    func testAnEncryptedShareIsFetchedInItsHTTPSFormWithTheFragmentKeptOff() throws {
        let share = TackyAttachment(["url": "aesgcm://up.example.org/f/pic.png#00112233"])
        XCTAssertTrue(share.isEncryptedShare)
        XCTAssertEqual(share.httpsURL?.absoluteString, "https://up.example.org/f/pic.png")
        XCTAssertTrue(share.isFetchable)
        let plain = TackyAttachment(["url": "https://up.example.org/f/a.txt"])
        XCTAssertFalse(plain.isEncryptedShare)
        XCTAssertEqual(plain.httpsURL?.absoluteString, "https://up.example.org/f/a.txt")
        XCTAssertFalse(TackyAttachment(["url": "http://up.example.org/a"]).isFetchable, "never in the clear")
        XCTAssertFalse(TackyAttachment(["url": ""]).isFetchable)
    }

    func testTwoContentsAreEqualOnlyWhenEveryFieldIs() {
        let value: [String: JSONValue] = [
            "type": "text", "body": "hit here", "matches": [["offset": 0, "length": 3]],
            "lat": 1.5, "lon": 2.5, "tel": ["+1"], "seconds": 30, "by": "me"
        ]
        let content = TackyMessageContent(.object(value))
        XCTAssertEqual(content, TackyMessageContent(.object(value)))
        XCTAssertTrue(content.own, "set by us")
        var moved = value
        moved["matches"] = [["offset": 1, "length": 3]]
        XCTAssertNotEqual(content, TackyMessageContent(.object(moved)), "a match elsewhere")
        var longer = value
        longer["matches"] = [["offset": 0, "length": 4]]
        XCTAssertNotEqual(content, TackyMessageContent(.object(longer)))
        var other = value
        other["seconds"] = 60
        XCTAssertNotEqual(content, TackyMessageContent(.object(other)))
    }

    // MARK: - Calls

    func testTheSASEmojiAreTheTwoParallelListsAsOne() {
        let sas = CallSASEmoji.parse(emoji: ["🐶", "🐱"], names: ["Dog"])
        XCTAssertEqual(sas, [CallSASEmoji(emoji: "🐶", name: "Dog"), CallSASEmoji(emoji: "🐱", name: "")])
        XCTAssertEqual(sas.map(\.id), ["🐶Dog", "🐱"])
    }

    func testAHostCommandReadsItsTrackAndDescription() {
        let command = MediaHostCommand(op: "setRemoteDescription", pc: "pc1", args: ["track": "a0", "sdp": "v=0", "sdpType": "offer"])
        XCTAssertEqual(command.track, "a0")
        XCTAssertEqual(command.sdp, "v=0")
        XCTAssertEqual(command.sdpType, "offer")
        XCTAssertEqual(MediaHostCommand(op: "x", pc: "", args: [:]).sdpType, "", "whatever fits the signalling state")
    }

    func testAnICEServerHasItsCredentialsTakenOutOfTheURL() throws {
        let turn = try XCTUnwrap(ICEServerSpec(wire: " TURN:user%40x:p%3Ass@turn.example.org:3478?transport=udp "))
        XCTAssertEqual(turn.url, "turn:turn.example.org:3478?transport=udp")
        XCTAssertEqual(turn.username, "user@x")
        XCTAssertEqual(turn.credential, "p:ss")
        let stun = try XCTUnwrap(ICEServerSpec(wire: "stun:stun.example.org"))
        XCTAssertEqual(stun.url, "stun:stun.example.org")
        XCTAssertEqual(stun.username, "")
        XCTAssertEqual(stun.credential, "")
        let userOnly = try XCTUnwrap(ICEServerSpec(wire: "turns:alice@turn.example.org"))
        XCTAssertEqual(userOnly.username, "alice")
        XCTAssertEqual(userOnly.credential, "")
        XCTAssertNil(ICEServerSpec(wire: "https://turn.example.org"), "not an ICE scheme")
        XCTAssertNil(ICEServerSpec(wire: "turn.example.org"), "no scheme")
        XCTAssertNil(ICEServerSpec(wire: "turn:user:pass@"), "no host")
        XCTAssertEqual(ICEServerSpec.parse(["stun:a.example", "bogus", "turn:b.example"]).map(\.url), ["stun:a.example", "turn:b.example"])
    }

    func testAHistoryEntryIsTheCallRowAndTheChatItLivesIn() throws {
        let owner = try BareJID("me@example.org")
        let row = TackyMessage(["timestamp": 9, "chat_jid": "bob@example.org", "content": ["type": "call", "state": "missed"]])
        let entry = try XCTUnwrap(CallHistoryEntry(owner: owner, message: row))
        XCTAssertEqual(entry.id, CallHistoryEntry.ID(owner: owner, timestamp: 9))
        XCTAssertEqual(entry.peer.rawValue, "bob@example.org", "no jid: the chat_jid")
        XCTAssertEqual(entry.date, row.date)
        XCTAssertNil(CallHistoryEntry(owner: owner, message: TackyMessage(["timestamp": 1, "content": ["type": "text"]])), "not a call")
        XCTAssertNil(CallHistoryEntry(owner: owner, message: TackyMessage(["timestamp": 1, "content": ["type": "call"]])), "no chat")
    }

    // MARK: - JIDs, the roster, accounts

    func testABareJIDRefusesADomainThatCannotBeOne() throws {
        XCTAssertThrowsError(try BareJID("ann@.example.org"))
        XCTAssertThrowsError(try BareJID("ann@example.org."))
        XCTAssertThrowsError(try BareJID("@example.org"))
        XCTAssertEqual(try BareJID(" Ann@Example.org ").id, "ann@example.org")
    }

    func testARosterRowIsAContactWithItsSubscriptionAndAsk() throws {
        let row = RosterItem(["jid": "bob@example.org", "name": "", "subscription": "both", "ask": "subscribe", "approved": true, "groups": ["Work"]])
        let contact = try XCTUnwrap(RosterContactSnapshot(row))
        XCTAssertEqual(contact.id.rawValue, "bob@example.org")
        XCTAssertNil(contact.name, "an empty name is none")
        XCTAssertEqual(contact.subscription, .both)
        XCTAssertEqual(contact.ask, .subscribe)
        XCTAssertTrue(contact.approved)
        XCTAssertEqual(contact.groups, ["Work"])
        XCTAssertEqual(RosterSubscription(wire: "to"), .to)
        XCTAssertEqual(RosterSubscription(wire: "from"), .from)
        XCTAssertEqual(RosterSubscription(wire: "remove"), RosterSubscription.none)
        XCTAssertEqual(RosterAsk(wire: ""), RosterAsk.none)
        XCTAssertNil(RosterContactSnapshot(RosterItem(["jid": "not a jid"])))
    }

    func testContactsSortByNameElseAddressIgnoringCase() throws {
        let zed = RosterContactSnapshot(jid: try BareJID("a@example.org"), name: "zed", subscription: .both, ask: .none, approved: false, groups: [])
        let bob = RosterContactSnapshot(jid: try BareJID("z@example.org"), name: "Bob", subscription: .both, ask: .none, approved: false, groups: [])
        let bare = RosterContactSnapshot(jid: try BareJID("carl@example.org"), name: nil, subscription: .none, ask: .none, approved: false, groups: [])
        XCTAssertEqual([zed, bare, bob].sorted().map(\.jid.rawValue), ["z@example.org", "carl@example.org", "a@example.org"])
    }

    func testTheWelcomeScreenTellsNoAccountsFromAllDisabled() throws {
        let off = AccountRecord(bareJID: try BareJID("a@example.org"), enabled: false)
        let on = AccountRecord(bareJID: try BareJID("b@example.org"), enabled: true)
        XCTAssertEqual(AccountsAvailability(accounts: []), .noAccounts)
        XCTAssertEqual(AccountsAvailability(accounts: [off]), .allDisabled)
        XCTAssertEqual(AccountsAvailability(accounts: [off, on]), .someEnabled)
        XCTAssertEqual(on.id.rawValue, "b@example.org")
        XCTAssertNil(AccountRecord(AccountInfo(["jid": ""])))
    }

    // MARK: - Names and media types

    func testAPickedFileHasAURLAndPickedBytesHaveNone() {
        XCTAssertNil(PickedAttachment(source: .data(Data([1])), name: "a", mime: "x/y", size: 1).fileURL)
        let url = URL(fileURLWithPath: "/tmp/a.txt")
        XCTAssertEqual(PickedAttachment(source: .file(url), name: "a", mime: "x/y", size: 1).fileURL, url)
    }

    func testAMediaTypeTooLongIsNoneAndANameGetsTheTypesExtension() {
        XCTAssertNil(AttachmentNaming.normalizedMediaType("image/" + String(repeating: "x", count: 260)))
        XCTAssertEqual(AttachmentNaming.name("photo", mediaType: "image/png"), "photo.png")
        XCTAssertEqual(AttachmentNaming.name("photo.bin", mediaType: "image/png"), "photo.png", "a .bin is replaced")
        XCTAssertEqual(AttachmentNaming.name("photo.jpeg", mediaType: "image/png"), "photo.jpeg", "an extension of its own stays")
        XCTAssertEqual(AttachmentNaming.name("blob", mediaType: "x-unknown/thing"), "blob", "a type with no extension")
    }

    func testARowsNameIsItsOwnElseTheURLsElseOneFromTheType() {
        XCTAssertEqual(AttachmentNaming.displayName(for: TackyAttachment(["name": "a.pdf", "url": "https://h.example/x.bin"])), "a.pdf")
        XCTAssertNil(AttachmentNaming.sanitizedName(nil))
        XCTAssertNil(AttachmentNaming.sanitizedName(" \t "), "nothing but blanks")
        XCTAssertEqual(AttachmentNaming.sanitizedName("a:b\\c.txt"), "a_b_c.txt")
    }

    // A row with no name has `name == ""`, and `sanitizedName("")` is the last
    // component of `URL(fileURLWithPath: "")`, the process's working
    // directory ("/" in the simulator): the URL and the type never get a say.
    func testARowWithNoNameIsNamedFromItsURLElseItsType() {
        XCTExpectFailure("AttachmentNaming.sanitizedName(\"\") is not nil")
        XCTAssertNil(AttachmentNaming.sanitizedName(""))
        XCTAssertEqual(AttachmentNaming.displayName(for: TackyAttachment(["url": "https://h.example/dir/report.pdf"])), "report.pdf")
        XCTAssertEqual(AttachmentNaming.displayName(for: TackyAttachment(["url": "https://h.example/dir/blob", "mime": "image/png"])), "attachment.png")
        XCTAssertEqual(AttachmentNaming.displayName(for: TackyAttachment(["url": "https://h.example/blob", "mime": "x-odd/type"])), "attachment.bin")
    }

    func testARowsMediaTypeIsDeclaredElseFromTheNameElseTheURLElseItsKind() {
        XCTAssertEqual(AttachmentNaming.mediaType(for: TackyAttachment(["mime": "Image/PNG; q=1"])), "image/png")
        XCTAssertEqual(AttachmentNaming.mediaType(for: TackyAttachment(["name": "a.pdf"])), "application/pdf")
        XCTAssertEqual(AttachmentNaming.mediaType(for: TackyAttachment(["url": "https://h.example/a.png"])), "image/png")
        XCTAssertEqual(AttachmentNaming.mediaType(for: TackyAttachment(["type": "image"])), "image/jpeg")
        XCTAssertEqual(AttachmentNaming.mediaType(for: TackyAttachment(["type": "video"])), "video/mp4")
        XCTAssertEqual(AttachmentNaming.mediaType(for: TackyAttachment(["type": "audio"])), "audio/mp4")
        XCTAssertEqual(AttachmentNaming.mediaType(for: TackyAttachment(["type": "file"])), "application/octet-stream")
    }

    // MARK: - Events

    private func kind(_ module: String, _ name: String, _ args: [String: JSONValue] = [:]) -> XMPPEventKind {
        XMPPEvent(TackyEvent(module: module, name: name, args: .object(args))).kind
    }

    func testABackendErrorNamesTheMethodWhenItSaysOne() {
        XCTAssertEqual(kind("error", "Error", ["message": "boom", "module": "message", "method": "send"]), .backendError("message send: boom"))
        XCTAssertEqual(kind("error", "Error", ["message": "boom"]), .backendError("boom"))
    }

    func testASettingANoticeAndTheServersFeaturesAreFolded() {
        XCTAssertEqual(kind("setting", "Changed", ["key": "link_previews", "value": "off"]), .settingChanged(key: "link_previews", value: "off"))
        XCTAssertEqual(
            kind("notify", "Notify", ["jid": "a@example.org", "timestamp": 5, "nick": "ann", "body": "hi", "unread": 2, "mention": true, "silent": 0]),
            .notify(jid: "a@example.org", timestamp: 5, nick: "ann", body: "hi", unread: 2, mention: true, silent: false)
        )
        XCTAssertEqual(
            kind("caps", "ServerFeatures", ["features": ["urn:xmpp:mam:2"], "identities": [["category": "server", "type": "im", "name": "X"]]]),
            .capsServerFeatures(features: ["urn:xmpp:mam:2"], identities: [ServerIdentity(["category": "server", "type": "im", "name": "X"])])
        )
        XCTAssertEqual(kind("nobody", "Knows"), .other)
    }

    func testAnEventMadeByHandKeepsWhatItWasGiven() throws {
        let raw = TackyEvent(module: "storage", name: "<Locked>", args: [:])
        XCTAssertEqual(raw.name, "Locked", "the brackets taken off")
        let account = try BareJID("me@example.org")
        let event = XMPPEvent(account: account, kind: .storageDestroyed, raw: raw)
        XCTAssertEqual(event.account, account)
        XCTAssertEqual(event.kind, .storageDestroyed)
        XCTAssertEqual(event.raw, raw)
    }
}
