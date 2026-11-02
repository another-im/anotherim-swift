import AnotherModels
import AnotherModelsFixtures
import Foundation
import Testing

// swift-testing has its own Attachment.
private typealias Attachment = AnotherModels.Attachment

struct WireRulesTests {
    @Test func deliveryPeerWinsOverServer() {
        #expect(Delivery(server: "failed", remote: "read") == .failed)
        #expect(Delivery(server: "sent", remote: "displayed") == .read)
        #expect(Delivery(server: "read", remote: "") == .read)
        #expect(Delivery(server: "sent", remote: "received") == .delivered)
        #expect(Delivery(server: "pending", remote: "") == .sending)
        #expect(Delivery(server: "uploading", remote: "") == .sending)
        #expect(Delivery(server: "sent", remote: "") == .sent)
        #expect(Delivery(server: "", remote: "") == .sent)
    }

    @Test func attachmentKindByKindThenTypeThenMime() {
        #expect(Attachment.Kind(kind: "voice", type: "audio", mime: "audio/ogg") == .voice)
        #expect(Attachment.Kind(kind: "video_note", type: "video", mime: "video/mp4") == .videoNote)
        #expect(Attachment.Kind(kind: "sticker", type: "image", mime: "image/webp") == .sticker)
        #expect(Attachment.Kind(kind: "", type: "", mime: "IMAGE/GIF") == .gif)
        #expect(Attachment.Kind(kind: "", type: "image", mime: "") == .image)
        #expect(Attachment.Kind(kind: "", type: "", mime: "video/quicktime") == .video)
        #expect(Attachment.Kind(kind: "", type: "", mime: "audio/mpeg") == .audio)
        #expect(Attachment.Kind(kind: "", type: "", mime: "application/pdf") == .file)
    }

    @Test func presenceHasTwoConventions() {
        #expect(Presence(show: "") == .online)
        #expect(Presence(show: "chat") == .online)
        #expect(Presence(show: "xa") == .away)
        #expect(Presence(show: "dnd") == .busy)
        #expect(Presence(show: "unavailable") == .offline)
        #expect(Presence(chatListShow: "") == .offline)
        #expect(Presence(chatListShow: "available") == .online)
        #expect(Presence(chatListShow: "away") == .away)
    }

    @Test func rankFromRoleAndAffiliation() {
        #expect(Occupant.Rank(role: "participant", affiliation: "owner") == .owner)
        #expect(Occupant.Rank(role: "moderator", affiliation: "admin") == .admin)
        #expect(Occupant.Rank(role: "moderator", affiliation: "member") == .moderator)
        #expect(Occupant.Rank(role: "visitor", affiliation: "none") == .reader)
        #expect(Occupant.Rank(role: "participant", affiliation: "none") == .member)
        #expect(Occupant.Rank(role: "none", affiliation: "member") == .member)
        #expect(Occupant.Rank(role: "moderator", affiliation: "outcast") == .none)
        #expect(Occupant.Rank.member.badge == nil)
        #expect(Occupant.Rank.reader.badge == "Reader")
    }

    @Test func muteExpires() {
        let now = Fixtures.now
        #expect(Mute(muted: false, until: "never", now: now) == nil)
        #expect(Mute(muted: true, until: "", now: now) == .forever)
        #expect(Mute(muted: true, until: "never", now: now) == .forever)
        #expect(Mute(muted: true, until: "2026-11-01T13:00:00Z", now: now) == .until(now.addingTimeInterval(3600)))
        #expect(Mute(muted: true, until: "2026-11-01T11:00:00Z", now: now) == nil)
    }

    @Test func subscription() {
        #expect(Contact.subscription("both") == .mutual)
        #expect(Contact.subscription("to") == .theyShare)
        #expect(Contact.subscription("from") == .weShare)
        #expect(Contact.subscription("none") == .none)
    }

    @Test func connection() {
        #expect(Account.Connection("connected") == .online)
        #expect(Account.Connection("binding") == .synchronizing)
        #expect(Account.Connection("authenticating") == .connecting)
        #expect(Account.Connection("waiting") == .reconnecting(retryIn: nil))
        #expect(Account.Connection("suspended") == .offline)
    }
}

struct CallTests {
    /// The old transcript took `is_outgoing`, always false on a call row.
    @Test func directionComesFromTheCall() {
        #expect(CallLog(state: "ended", direction: "out", video: false, durationMilliseconds: 61_500).outgoing)
        #expect(CallLog(state: "ended", direction: "out", video: false, durationMilliseconds: 61_500).durationText == "1:01")
        #expect(CallLog(state: "other_device", direction: "in", video: false, durationMilliseconds: 0).outcome == .otherDevice)
    }

    @Test func onlyMissedAndFailedAlarm() {
        #expect(CallLog(outcome: .missed, outgoing: false).isAlarming)
        #expect(CallLog(outcome: .failed, outgoing: true).isAlarming)
        #expect(!CallLog(outcome: .declined, outgoing: false).isAlarming)
        #expect(!CallLog(outcome: .unanswered, outgoing: true).isAlarming)
        #expect(CallLog(outcome: .unanswered, outgoing: false).isAlarming)
    }

    @Test func titles() {
        #expect(CallLog(outcome: .ended, outgoing: true).title == "Outgoing call")
        #expect(CallLog(outcome: .ended, outgoing: false, video: true).title == "Incoming video call")
        #expect(CallLog(outcome: .unanswered, outgoing: true).title == "No answer")
        #expect(CallLog(outcome: .missed, outgoing: false, video: true).title == "Missed video call")
        #expect(CallLog(outcome: .missed, outgoing: false).durationText == nil)
    }

    @Test func groupCallLegs() {
        typealias Participant = GroupCall.Participant
        #expect(Participant.leg(state: "active", preparing: true, jid: "a@b") == .preparing)
        #expect(Participant.leg(state: "active", preparing: false, jid: "a@b") == .connected)
        #expect(Participant.leg(state: "proceeded", preparing: false, jid: "a@b") == .connecting)
        #expect(Participant.leg(state: "ended", preparing: false, jid: "a@b") == .left)
        #expect(Participant.leg(state: "expected", preparing: false, jid: "a@b") == .waiting)
        #expect(Participant.leg(state: "expected", preparing: false, jid: "") == .unreachable)
        #expect(Participant.leg(state: "none", preparing: false, jid: nil) == .unreachable)
    }
}

struct MessageTests {
    /// The server's confirmation changes the key; the row must stay the same row.
    @Test func ownMessagesKeepTheirIDAcrossReKey() {
        let pending = MessageItem(key: 100, ownID: "abc", sender: Fixtures.me)
        let confirmed = MessageItem(key: 250, ownID: "abc", sender: Fixtures.me)
        #expect(pending.id == confirmed.id)
        #expect(MessageItem(key: 100, sender: Fixtures.alice).id == "ts:100")
        #expect(MessageItem(key: 1_793_534_400_000_000, sender: Fixtures.alice).date == Fixtures.now)
    }

    @Test func previewAuthor() {
        let mine = MessageItem(key: 1, sender: Fixtures.me, body: "hi")
        let theirs = MessageItem(key: 2, sender: Fixtures.alice, body: "hi")
        let call = MessageItem(key: 3, sender: Fixtures.me, kind: .call(CallLog(outcome: .ended, outgoing: true)))
        #expect(MessagePreview(mine).author == "You")
        #expect(MessagePreview(theirs).author == nil)
        #expect(MessagePreview(theirs, inRoom: true).author == "Alice Smith")
        #expect(MessagePreview(call).author == nil)
    }

    @Test func previewWords() {
        func preview(_ attachments: [Attachment] = [], kind: MessageItem.Kind = .media, body: String = "") -> MessagePreview {
            MessagePreview(MessageItem(key: 1, sender: Fixtures.alice, kind: kind, body: body, attachments: attachments))
        }
        #expect(preview([Attachment(kind: .image)]) == MessagePreview(symbol: "photo", text: "Photo"))
        #expect(preview([Attachment(kind: .image)], body: "The route").text == "The route")
        #expect(preview([Attachment(kind: .video, name: "clip.mp4")]).text == "Video")
        #expect(preview([Attachment(kind: .voice)]).text == "Voice message")
        #expect(preview([Attachment(kind: .file, name: "a.pdf")]).text == "a.pdf")
        #expect(preview([Attachment(kind: .image), Attachment(kind: .video)]).text == "Album")
        #expect(preview([Attachment(kind: .image), Attachment(kind: .file)]).text == "2 attachments")
        #expect(preview(kind: .retracted).text == "Message deleted")
        #expect(preview(kind: .sticker(emoji: nil)).text == "Sticker")
        #expect(preview(kind: .call(CallLog(outcome: .ended, outgoing: true, duration: 75))).text == "Outgoing call · 1:15")
        #expect(preview(kind: .unreadable(count: 3)).text == "3 messages not decrypted")
    }

    @Test func forwardedSaysSo() {
        var item = MessageItem(key: 1, sender: Fixtures.alice, body: "rain")
        item.forward = Forward(author: "bot")
        #expect(MessagePreview(item).text == "Forwarded: rain")
    }
}

struct FixturesTests {
    @Test func coverEveryState() {
        #expect(Fixtures.chats.count == 30)
        #expect(Set(Fixtures.chats.map(\.id)).count == 30)
        #expect(Fixtures.chats.contains { $0.invited } && Fixtures.chats.contains { $0.draft != nil } && Fixtures.chats.contains { !$0.typing.isEmpty })
        #expect(Set(Fixtures.transcript.map(\.id)).count == Fixtures.transcript.count)
        #expect(Fixtures.transcript.map(\.key) == Fixtures.transcript.map(\.key).sorted())
        let deliveries = Set(Fixtures.transcript.compactMap(\.delivery))
        #expect(deliveries == [.sending, .sent, .delivered, .read, .failed])
        #expect(Set(Fixtures.calls.map(\.log.outcome)).count == 6)
    }
}
