import AnotherFormat
import AnotherModels
import Foundation
import XCTest
@testable import AnotherIM

/// `Wire+Models`: the backend's rows (a message, a file, a chat list row,
/// a form) in the new screens' terms, each kind and each missing field.
@MainActor
final class WireModelsTests: XCTestCase {
    private let me = "me@example.org"

    private func item(_ fields: [String: JSONValue], inRoom: Bool = false) -> MessageItem {
        MessageItem(TackyMessage(.object(fields)), me: me, inRoom: inRoom)
    }

    private func kind(_ content: JSONValue, _ extra: [String: JSONValue] = [:]) -> MessageItem.Kind {
        var fields: [String: JSONValue] = ["timestamp": 1, "jid": "alice@example.org", "content": content]
        for (key, value) in extra { fields[key] = value }
        return item(fields).kind
    }

    func testOurRowAndTheirsInAChatAndInARoom() {
        let ours = item([
            "timestamp": 10, "jid": "alice@example.org", "is_outgoing": true, "own_id": "o1", "edited": true, "encryption": "omemo",
            "server_status": "delivered", "content": ["type": "text", "body": "Hi"], "has_history": true
        ])
        XCTAssertEqual(ours.key, 10)
        XCTAssertEqual(ours.sender.jid, me)
        XCTAssertTrue(ours.sender.isMe)
        XCTAssertEqual(ours.kind, .text)
        XCTAssertEqual(ours.body, "Hi")
        XCTAssertEqual(ours.delivery, .delivered)
        XCTAssertNil(ours.failReason)
        XCTAssertTrue(ours.edited)
        XCTAssertEqual(ours.encryption, .omemo)
        XCTAssertTrue(ours.hasHistory)
        XCTAssertFalse(ours.encryptFailed)

        let theirs = item(["timestamp": 11, "jid": "alice@example.org?join", "content": ["body": "Yo"]])
        XCTAssertEqual(theirs.sender, Sender(jid: "alice@example.org", name: "", isMe: false))
        XCTAssertNil(theirs.delivery)
        XCTAssertEqual(theirs.encryption, MessageItem.Encryption.none)
        XCTAssertNil(theirs.styled)

        let inRoom = item(["chat_jid": "club@conference.example.org?join", "from_jid": "club@conference.example.org/bob", "content": ["body": "Hey"]], inRoom: true)
        XCTAssertEqual(inRoom.sender.name, "bob", "the nick from the occupant address")
        let anonymous = item(["from_jid": "club@conference.example.org", "content": ["body": "Hey"]], inRoom: true)
        XCTAssertEqual(anonymous.sender.name, "club@conference.example.org", "no nick: the address")
        let noContent = item(["timestamp": 3])
        XCTAssertEqual(noContent.kind, .text)
    }

    func testAFailedRowSaysWhyAndAFailedEncryptionIsMarked() {
        let failed = item(["is_outgoing": true, "server_status": "failed", "fail_reason": "encrypt", "error": ""])
        XCTAssertEqual(failed.failReason, "encrypt")
        XCTAssertEqual(failed.delivery, .failed)
        XCTAssertTrue(failed.encryptFailed)
        let refused = item(["is_outgoing": true, "server_status": "failed", "fail_reason": "send", "error": "service-unavailable"])
        XCTAssertEqual(refused.failReason, "service-unavailable", "the server's words first")
        XCTAssertFalse(refused.encryptFailed)
        let theirs = item(["server_status": "failed", "fail_reason": "encrypt"])
        XCTAssertFalse(theirs.encryptFailed, "only ours")
    }

    func testRetractedAndUnreadableRows() {
        XCTAssertEqual(kind(["type": "text", "body": "x"], ["retracted": true]), .retracted)
        XCTAssertEqual(kind(["type": "unreadable", "count": 3]), .unreadable(count: 3))
        XCTAssertEqual(kind(["type": "unreadable"]), .unreadable(count: 1), "at least one")
        XCTAssertEqual(kind(["type": "text"], ["unreadable": "run"]), .unreadable(count: 1))
        XCTAssertEqual(kind(["type": "text"], ["unreadable": "no-key"]), .unreadable(count: 1))
    }

    func testMediaAStickerAndTheirCaptions() {
        let photo = item(["content": ["type": "media", "caption": "Look", "attachments": [["mime": "image/jpeg", "name": "a.jpg"]]]])
        XCTAssertEqual(photo.kind, .media)
        XCTAssertEqual(photo.body, "Look")
        XCTAssertEqual(photo.attachments.map(\.kind), [.image])
        let bare = item(["content": ["type": "media", "attachments": [["mime": "image/jpeg"], ["mime": "video/mp4"]]]])
        XCTAssertEqual(bare.body, "")
        XCTAssertEqual(bare.kind, .media, "two files are no sticker")
        XCTAssertEqual(kind(["type": "media", "caption": "😀", "attachments": [["kind": "sticker", "mime": "image/webp"]]]), .sticker(emoji: "😀"))
        XCTAssertEqual(kind(["type": "media", "attachments": [["kind": "sticker"]]]), .sticker(emoji: nil))
    }

    func testCallsInvitationsNoticesPlacesAndCards() {
        XCTAssertEqual(
            kind(["type": "call", "state": "missed", "direction": "in", "video": true, "duration_ms": 0]),
            .call(CallLog(state: "missed", direction: "in", video: true, durationMilliseconds: 0))
        )
        XCTAssertEqual(kind(["type": "invite", "room": "club@conference.example.org"]), .invitation(room: "club@conference.example.org", video: nil))
        XCTAssertEqual(kind(["type": "call_invite", "room": "club@conference.example.org", "video": true]), .invitation(room: "club@conference.example.org", video: true))
        XCTAssertEqual(kind(["type": "omemo_session"]), .notice)
        XCTAssertEqual(
            kind(["type": "location", "lat": 51.5, "lon": -0.1, "accuracy": 20, "name": "Office", "address": "1 Road"]),
            .location(Place(latitude: 51.5, longitude: -0.1, accuracy: 20, name: "Office", address: "1 Road"))
        )
        XCTAssertEqual(kind(["type": "location", "lat": 51.5]), .text, "half a place is no place")
        XCTAssertEqual(kind(["type": "contact", "jid": "bob@example.org", "name": "Bob", "tel": ["+1"]]), .contact(ContactCard(jid: "bob@example.org", name: "Bob", phones: ["+1"])))
        XCTAssertEqual(kind(["type": "something_new", "body": "?"]), .text)
        XCTAssertEqual(kind(["type": "poll"]), .text, "a poll without its poll")
    }

    func testATimerChangeIsANoticeInTheChangersName() {
        let theirs = item(["jid": "alice@example.org", "content": ["type": "ephemeral_timer", "seconds": 3600]])
        XCTAssertEqual(theirs.kind, .notice)
        XCTAssertEqual(theirs.body, MessageItem.timerNotice(seconds: 3600, mine: false, name: "alice"), "a contact by the local part")
        XCTAssertTrue(theirs.body.contains("alice"))
        let ours = item(["jid": "alice@example.org", "content": ["type": "ephemeral_timer", "seconds": 0, "by": "me"]])
        XCTAssertEqual(ours.body, MessageItem.timerNotice(seconds: 0, mine: true, name: ""))
        let inRoom = item(["from_jid": "club@conference.example.org/bob", "nick": "Bob", "content": ["type": "ephemeral_timer", "seconds": 0]], inRoom: true)
        XCTAssertEqual(inRoom.body, MessageItem.timerNotice(seconds: 0, mine: false, name: "Bob"))
        let sender = item(["jid": "noat", "content": ["type": "ephemeral_timer", "seconds": 60]])
        XCTAssertEqual(sender.body, MessageItem.timerNotice(seconds: 60, mine: false, name: "noat"))

        XCTAssertNotEqual(MessageItem.timerNotice(seconds: 0, mine: true, name: "x"), MessageItem.timerNotice(seconds: 0, mine: false, name: "x"))
        XCTAssertNotEqual(MessageItem.timerNotice(seconds: 60, mine: true, name: "x"), MessageItem.timerNotice(seconds: 60, mine: false, name: "x"))
        XCTAssertTrue(MessageItem.timerNotice(seconds: 0, mine: false, name: "Zed").contains("Zed"))
    }

    func testAPollIsItsQuestionOptionsAndOurChoices() {
        let deadline: Int64 = 1_800_000_000_000_000
        let poll = kind(["type": "poll", "poll": [
            "id": "p1", "question": "Lunch?", "description": "Today", "allow_multiple": true, "hide_results": true,
            "deadline": .number(Double(deadline)), "closed": false, "closes": "deadline", "verified": false,
            "options": [["emoji": "🍕", "label": "Pizza", "count": 2], ["emoji": "🥗", "label": "Salad"]], "my_choices": [0], "total": 2
        ]])
        XCTAssertEqual(poll, .poll(Poll(
            id: "p1", question: "Lunch?", description: "Today",
            options: [Poll.Option(emoji: "🍕", label: "Pizza", count: 2), Poll.Option(emoji: "🥗", label: "Salad", count: 0)],
            allowMultiple: true, hideResults: true, deadline: Date(microseconds: deadline), closed: false, closes: true,
            unverified: true, mine: [0], total: 2
        )))
        guard case .poll(let plain) = kind(["type": "poll", "poll": ["id": "p2", "question": "?"]]) else { return XCTFail("not a poll") }
        XCTAssertEqual(plain.description, "")
        XCTAssertNil(plain.deadline)
        XCTAssertFalse(plain.closes)
        XCTAssertFalse(plain.unverified, "not said: not doubted")
    }

    func testARepliesAuthorAndAForwardsDate() {
        let toUs = item(["reply_to_ts": 5, "reply_author_jid": .string(me), "reply_body": "Earlier"])
        XCTAssertEqual(toUs.reply?.key, 5)
        XCTAssertEqual(toUs.reply?.authorJID, me)
        XCTAssertEqual(toUs.reply?.preview, MessagePreview(replyKind: "", text: "Earlier"))
        let toBob = item(["reply_to_ts": 6, "reply_author_jid": "club@conference.example.org/bob"])
        XCTAssertEqual(toBob.reply?.author, "bob")
        let toAlice = item(["reply_id": "abc", "reply_author_jid": "alice@example.org"])
        XCTAssertEqual(toAlice.reply?.author, "alice")
        XCTAssertNil(toAlice.reply?.key, "by id only")
        XCTAssertNil(item(["timestamp": 1]).reply)

        XCTAssertEqual(item(["forward_author": "Carol", "forward_date": 1_700_000_000]).forward, Forward(author: "Carol", date: Date(timeIntervalSince1970: 1_700_000_000)))
        XCTAssertEqual(item(["forward_author": "Carol"]).forward, Forward(author: "Carol", date: nil))
        XCTAssertNil(item(["timestamp": 1]).forward)
    }

    func testTheRowsExtrasReactionsMentionsActionsAndLinks() {
        let pixel = Data([1, 2, 3])
        let row = item([
            "reactions": ["👍": ["reactors": ["bob@example.org"], "mine": true], "❤️": ["reactors": ["a", "b"]]],
            "mentions": [["begin": 0, "end": 4, "jid": "bob@example.org", "uri": "xmpp:x"], ["begin": 5, "end": 9, "uri": "xmpp:room/nick"], ["begin": 3, "end": 3, "uri": "x"]],
            "mentions_me": true, "untrusted_sender": true, "omemo_left_out": ["carol@example.org"],
            "actions": [["id": "yes", "label": "Yes"]], "responses": [["label": "OK", "value": "ok"]],
            "link_metadata": [
                ["url": "https://example.org", "title": "Example", "description": "A site", "site": "example", "image": .string("data:image/png;base64," + pixel.base64EncodedString())],
                ["url": ""]
            ]
        ])
        XCTAssertEqual(row.reactions, [Reaction(emoji: "❤️", reactors: ["a", "b"], mine: false), Reaction(emoji: "👍", reactors: ["bob@example.org"], mine: true)].sorted { $0.emoji < $1.emoji })
        XCTAssertEqual(row.mentions, [Mention(range: 0 ..< 4, target: "bob@example.org"), Mention(range: 5 ..< 9, target: "xmpp:room/nick")], "an empty range is dropped")
        XCTAssertTrue(row.mentionsMe)
        XCTAssertTrue(row.untrustedSender)
        XCTAssertEqual(row.leftOut, ["carol@example.org"])
        XCTAssertEqual(row.actions, [QuickAction(id: "yes", label: "Yes")])
        XCTAssertEqual(row.responses, [QuickResponse(label: "OK", value: "ok")])
        let link = row.links.first
        XCTAssertEqual(row.links.count, 1, "no address, no preview")
        XCTAssertEqual(link?.url.absoluteString, "https://example.org")
        XCTAssertEqual(link?.title, "Example")
        XCTAssertEqual(link?.summary, "A site")
        XCTAssertEqual(link?.site, "example")
        XCTAssertEqual(link?.image, pixel)
    }

    func testTheStylingTreeQuotesFencesAndRuns() {
        let styled = MessageItem.styled([
            ["kind": "quote", "blocks": [["kind": "plain", "runs": [["text": "quoted"]]]]],
            ["kind": "pre", "text": "let x = 1"],
            ["kind": "plain", "runs": [["text": "*bold*", "styles": ["bold", "sparkly"], "marker": true]]],
            [:]
        ])
        XCTAssertEqual(styled, [
            .quote([.plain([StyledRun(text: "quoted")])]),
            .pre("let x = 1"),
            .plain([StyledRun(text: "*bold*", styles: [.bold], marker: true)]),
            .plain([])
        ])
        XCTAssertNil(MessageItem.styled(.null))
        XCTAssertNil(MessageItem.styled([]))
        XCTAssertEqual(item(["styled": [["kind": "pre", "text": "x"]]]).styled, [.pre("x")])
    }

    func testADataURIsBytesInBase64OrPercentEncoded() {
        XCTAssertEqual(MessageItem.dataURI("data:image/png;base64,AQID"), Data([1, 2, 3]))
        XCTAssertEqual(MessageItem.dataURI("data:text/plain,a%20b"), Data("a b".utf8))
        XCTAssertNil(MessageItem.dataURI("https://example.org/a.png"))
        XCTAssertNil(MessageItem.dataURI("data:nocomma"))
        XCTAssertNil(MessageItem.dataURI(""))
    }

    func testAFileIsItsKindBoxDurationAndPreview() {
        let file = Attachment(TackyAttachment([
            "url": "https://example.org/v.mp4", "name": "v.mp4", "mime": "video/mp4", "size": 2048,
            "thumb_width": 640, "thumb_height": 480, "duration": 1500, "thumb": "data:image/png;base64,AQID"
        ]))
        XCTAssertEqual(file.kind, .video)
        XCTAssertEqual(file.name, "v.mp4")
        XCTAssertEqual(file.mime, "video/mp4")
        XCTAssertEqual(file.size, 2048)
        XCTAssertEqual(file.aspect, 640.0 / 480.0)
        XCTAssertEqual(file.duration, 1.5)
        XCTAssertEqual(file.thumbnail, Data([1, 2, 3]))
        XCTAssertEqual(file.url?.absoluteString, "https://example.org/v.mp4")

        let bare = Attachment(TackyAttachment(["thumb_width": 640]))
        XCTAssertNil(bare.size)
        XCTAssertNil(bare.aspect, "one side is no box")
        XCTAssertNil(bare.duration)
        XCTAssertNil(bare.thumbnail)
        XCTAssertNil(bare.url)
        XCTAssertEqual(bare.kind, .file)
    }

    func testARoomRowOfTheChatList() {
        let entry = ChatEntry([
            "jid": "club@conference.example.org?join", "name": "  Club  ", "groupchat": true, "room_state": "joined",
            "unread": 3, "unread_mentions": 1, "pinned": 2, "muted": true, "notify": "none", "draft": "half", "invited": true,
            "last_activity": 1_700_000_000_000_000, "groups": ["Work"],
            "last_message": ["timestamp": 7, "is_outgoing": true, "server_status": "delivered", "encryption": "omemo", "content": ["body": "Hi"]]
        ])
        let chat = ChatSummary(entry, account: me)
        XCTAssertEqual(chat.id, ChatID(account: me, jid: "club@conference.example.org"))
        XCTAssertEqual(chat.title, "Club")
        XCTAssertTrue(chat.isRoom)
        XCTAssertNil(chat.presence)
        XCTAssertEqual(chat.roomState, .joined)
        XCTAssertEqual(chat.last?.text, "Hi")
        XCTAssertEqual(chat.date, Date(microseconds: 1_700_000_000_000_000))
        XCTAssertEqual([chat.unread, chat.unreadMentions, chat.pinned], [3, 1, 2])
        XCTAssertEqual(chat.mute, .forever)
        XCTAssertEqual(chat.draft, "half")
        XCTAssertTrue(chat.encrypted)
        XCTAssertTrue(chat.invited)
        XCTAssertFalse(chat.isSelf)
        XCTAssertEqual(chat.notify, NotifyLevel.none)
        XCTAssertEqual(chat.lastDelivery, .delivered)
        XCTAssertEqual(chat.lastKey, 7)
        XCTAssertEqual(chat.groups, ["Work"])
        XCTAssertNil(chat.address)
        XCTAssertEqual(chat.wireJID, "club@conference.example.org?join")

        let mentions = ChatSummary(ChatEntry(["jid": "club@conference.example.org?join", "groupchat": true, "muted": true, "notify": "mention"]), account: me)
        XCTAssertEqual(mentions.notify, .mentions)
        XCTAssertEqual(mentions.title, "club", "no name: the local part")
        let loud = ChatSummary(ChatEntry(["jid": "club@conference.example.org?join", "groupchat": true]), account: me)
        XCTAssertEqual(loud.notify, .all)
        XCTAssertNil(loud.roomState, "no state said")
        XCTAssertNil(loud.mute)
    }

    func testAContactRowOfTheChatList() {
        let chat = ChatSummary(ChatEntry([
            "jid": "alice@example.org", "name": "Mom", "name_source": "carried", "presence": "away", "blocked": true,
            "last_message": ["timestamp": 8, "content": ["body": "Call me"]]
        ]), account: me)
        XCTAssertEqual(chat.wireJID, "alice@example.org")
        XCTAssertEqual(chat.presence, Presence(chatListShow: "away"))
        XCTAssertNil(chat.roomState)
        XCTAssertNil(chat.notify)
        XCTAssertNil(chat.draft)
        XCTAssertNil(chat.lastDelivery, "the last is theirs")
        XCTAssertFalse(chat.encrypted)
        XCTAssertTrue(chat.blocked)
        XCTAssertEqual(chat.address, "alice@example.org", "a name nobody vouched for goes with the address")

        let saved = ChatSummary(ChatEntry(["jid": .string(me)]), account: me)
        XCTAssertTrue(saved.isSelf)
        XCTAssertNil(saved.last)
        XCTAssertNil(saved.date)
        XCTAssertNil(saved.lastKey)
        XCTAssertEqual(saved.presence, Presence(chatListShow: ""))
        XCTAssertTrue(ChatSummary(ChatEntry(["jid": "notes@example.org", "self": true]), account: me).isSelf)
        XCTAssertEqual(ChatSummary(ChatEntry(["jid": "noat"]), account: me).title, "noat")
    }

    func testAWireFormWithItsPictures() {
        let wire = TackyTypes.DataForm(fromWire: [
            "fields": [
                ["var": "ocr", "type": "text-single", "label": "Text", "desc": "Type it", "required": true, "value": ["x"]],
                ["type": "fixed", "label": "Note", "options": [["label": "A"], ["value": "b"]]]
            ]
        ])
        let form = AnotherFormat.DataForm(wire, media: ["ocr": TackyTypes.AdhocStageMedia(fromWire: ["data": "AQID"])])
        XCTAssertEqual(form.title, "")
        XCTAssertEqual(form.instructions, "")
        XCTAssertEqual(form.fields.map(\.variable), ["ocr", ""])
        XCTAssertEqual(form.fields.map(\.kind), [.text, .fixed])
        XCTAssertEqual(form.fields.first?.description, "Type it")
        XCTAssertEqual(form.fields.first?.values, ["x"])
        XCTAssertEqual(form.fields.first?.media, Data([1, 2, 3]))
        XCTAssertNil(form.fields.last?.media)
        XCTAssertEqual(form.fields.last?.description, "")
        XCTAssertEqual(form.fields.last?.options, [FormField.Option(label: "A", value: ""), FormField.Option(label: "", value: "b")])
        XCTAssertEqual(AnotherFormat.DataForm(wire).fields.first?.media, nil, "no pictures given")
    }
}
