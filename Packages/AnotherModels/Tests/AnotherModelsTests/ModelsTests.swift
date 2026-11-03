import AnotherModels
import AnotherModelsFixtures
import Foundation
import Testing

// swift-testing has its own Attachment.
private typealias Attachment = AnotherModels.Attachment

struct WireRulesTests {
    @Test func chatIDIsSpelledAsLibtackyFilesIt() {
        let chat = ChatID(account: " Me@Another.IM", jid: "Bob@X.org/Phone ")
        #expect(chat == ChatID(account: "me@another.im", jid: "bob@x.org/Phone"))
        #expect(ChatID(account: "a@b", jid: "Room@MUC.x?join").jid == "room@muc.x?join")
    }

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

    @Test func attachmentKindByNameWhenTheTypesSayFile() {
        #expect(Attachment.Kind(kind: "", type: "file", mime: "", name: "72E19D7A-30DD-B4D8.MOV") == .video)
        #expect(Attachment.Kind(kind: "", type: "file", mime: "application/octet-stream", name: "a.m4a") == .audio)
        #expect(Attachment.Kind(kind: "", type: "file", mime: "", name: "cat.gif") == .gif)
        #expect(Attachment.Kind(kind: "", type: "file", mime: "", name: "IMG_1.heic") == .image)
        #expect(Attachment.Kind(kind: "", type: "file", mime: "", name: "report.pdf") == .file)
        #expect(Attachment.Kind(kind: "", type: "file", mime: "", name: "README") == .file)
        #expect(Attachment.Kind(kind: "", type: "file", mime: "application/pdf", name: "clip.mov") == .file, "a media type that says what it is wins")
        #expect(Attachment.Kind(kind: "", type: "", mime: "audio/mpeg", name: "x.mov") == .audio, "a media type wins over the name")
    }

    @Test func quotesAreSaidAsTheirRows() {
        #expect(MessagePreview(replyKind: "", text: "hi") == MessagePreview(text: "hi"))
        #expect(MessagePreview(replyKind: "image", text: "") == MessagePreview(symbol: "photo", text: "Photo"))
        #expect(MessagePreview(replyKind: "image", text: "The route") == MessagePreview(symbol: "photo", text: "The route"))
        #expect(MessagePreview(replyKind: "video_note", text: "") == MessagePreview(symbol: "video.circle", text: "Video message"))
        #expect(MessagePreview(replyKind: "voice", text: "") == MessagePreview(symbol: "mic", text: "Voice message"))
        #expect(MessagePreview(replyKind: "sticker", text: "") == MessagePreview(symbol: "face.smiling", text: "Sticker"))
        #expect(MessagePreview(replyKind: "album", text: "") == MessagePreview(symbol: "photo.on.rectangle", text: "Album"))
        #expect(MessagePreview(replyKind: "file", text: "72E19D7A.mov") == MessagePreview(symbol: "video", text: "Video"))
        #expect(MessagePreview(replyKind: "file", text: "report.pdf") == MessagePreview(symbol: "doc", text: "report.pdf"))
        #expect(MessagePreview(replyKind: "audio", text: "song.mp3") == MessagePreview(symbol: "music.note", text: "song.mp3"))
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

    @Test func aCallOnTheScreenIsLiveUntilItIsOver() {
        let peer = ChatID(account: Fixtures.account, jid: Fixtures.alice.jid)
        var call = OngoingCall(id: "sid", peer: peer, name: "Alice", outgoing: false, phase: .incoming)
        #expect(CallsState(call: call).isLive)
        call.phase = .ended
        #expect(!CallsState(call: call).isLive)
        #expect(CallsState(group: GroupCall(chat: peer, room: "call@conference.example.org")).isLive)
        #expect(!CallsState().isLive)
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
        #expect(preview([Attachment(kind: .gif)]).text == "GIF")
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

struct MemberActionTests {
    @Test func handingOverTheRoomAsksFirstWithoutAReason() {
        #expect(MemberAction.makeOwner.asksFirst && !MemberAction.makeOwner.isDestructive)
        #expect(MemberAction.makeAdmin.asksFirst && !MemberAction.makeAdmin.isDestructive)
        #expect(MemberAction.ban.asksFirst && MemberAction.ban.isDestructive)
        #expect(!MemberAction.makeModerator.asksFirst)
        #expect(!MemberAction.grantVoice.asksFirst)
    }
}

struct RoomExitTests {
    @Test func aRoomRowSaysWhyWeAreOut() {
        #expect(RoomExit(roomState: "joined", reason: "") == nil)
        #expect(RoomExit(roomState: "joining", reason: "") == nil)
        #expect(RoomExit(roomState: "idle", reason: "") == .left)
        #expect(RoomExit(roomState: "error", reason: "not-authorized") == .refused(.password))
        #expect(RoomExit(roomState: "error", reason: "conflict: Nickname is in use") == .refused(.nickTaken))
        #expect(RoomExit(roomState: "error", reason: "registration-required") == .refused(.membersOnly))
        #expect(RoomExit(roomState: "error", reason: "something odd ") == .refused(.other("something odd")))
    }

    @Test func refusalsAreReadByWholeWords() {
        #expect(RoomRefusal("joined successfully") == .other("joined successfully"), "full is not in successfully")
        #expect(RoomRefusal("The room is full") == .unavailable)
        #expect(RoomRefusal("item-not-found") == .notFound)
        #expect(RoomRefusal("forbidden") == .banned)
        #expect(RoomRefusal("remote-server-timeout") == .timeout)
    }

    @Test func statusCodesNameWhatTheRoomDid() {
        #expect(RoomExit(codes: [301]) == .banned(by: "", reason: ""))
        #expect(RoomExit(codes: [307]) == .kicked(by: "", reason: ""))
        #expect(RoomExit(codes: [321]) == .membershipRevoked)
        #expect(RoomExit(codes: [322]) == .becameMembersOnly)
        #expect(RoomExit(codes: [332]) == .serviceShutdown)
        #expect(RoomExit(codes: [307, 333]) == nil, "a technical removal is just rejoined")
        #expect(RoomExit(codes: [110]) == nil)
    }

    @Test func aBanOrAGoneRoomHasNothingToRejoin() {
        #expect(RoomExit.banned(by: "", reason: "").isFinal)
        #expect(RoomExit.destroyed(reason: "").isFinal)
        #expect(RoomExit.refused(.notFound).isFinal)
        #expect(!RoomExit.kicked(by: "", reason: "").isFinal)
        #expect(!RoomExit.refused(.password).isFinal)
    }
}

struct PollTests {
    @Test func resultsShowOnceVotedOrOverAndADeadlineEndsIt() {
        let now = Date(timeIntervalSince1970: 1_000)
        var poll = Poll(id: "p", question: "?", options: [Poll.Option(emoji: "1️⃣", label: "a")], deadline: now.addingTimeInterval(60))
        #expect(!poll.isOver(at: now) && !poll.showsResults(at: now))
        #expect(poll.isOver(at: now.addingTimeInterval(60)) && poll.showsResults(at: now.addingTimeInterval(60)))
        poll.mine = [0]
        #expect(poll.showsResults(at: now) && !poll.isOver(at: now))
        poll = Poll(id: "", question: "?", options: [], closes: true)
        #expect(poll.isOver(at: now))
    }
}

struct XMPPLinkTests {
    @Test func whatALinkAsks() {
        #expect(XMPPLink("xmpp:alice@example.org") == XMPPLink(jid: "alice@example.org", action: .chat(body: nil)))
        #expect(XMPPLink("xmpp:alice@example.org?message;body=hi%20there")?.action == .chat(body: "hi there"))
        #expect(XMPPLink("XMPP:hike@rooms.x.org?join;password=s3")?.action == .join(password: "s3"))
        #expect(XMPPLink("xmpp:bob@x.org?roster;name=Bob")?.action == .addContact(name: "Bob"))
        #expect(XMPPLink("xmpp:bob@x.org?roster;preauth=abc")?.action == .invitation, "an invitation is not a plain add")
        #expect(XMPPLink("xmpp:bob@x.org?omemo-sid-123=abcd")?.action == .other("omemo-sid-123=abcd"))
        #expect(XMPPLink("https://example.org") == nil)
    }
}

struct TagFilterTests {
    private func chat(_ jid: String, room: Bool = false, unread: Int = 0, groups: [String] = []) -> ChatSummary {
        var row = ChatSummary(id: ChatID(account: Fixtures.account, jid: jid), title: jid, isRoom: room, unread: unread)
        row.groups = groups
        return row
    }

    @Test func chosenChatsSelectorsAndWhatHoldsForAll() {
        var filter = TagFilter()
        #expect(filter.matches(chat("a@x.org")), "an empty filter is everything")
        filter.chats = ["a@x.org"]
        #expect(filter.matches(chat("a@x.org")) && !filter.matches(chat("b@x.org")), "chosen chats alone are those chats")
        filter.kind = "muc"
        #expect(filter.matches(chat("a@x.org")) && filter.matches(chat("r@rooms.x.org", room: true)) && !filter.matches(chat("b@x.org")))
        filter.unread = true
        #expect(!filter.matches(chat("a@x.org")), "unread holds even for a chosen chat")
        var work = TagFilter()
        work.groups = ["Work"]
        work.jid = "*@x.org"
        #expect(work.matches(chat("bob@x.org", groups: ["Work"])) && !work.matches(chat("bob@y.org", groups: ["Work"])) && !work.matches(chat("bob@x.org")))
        work.exclude = ["bob@x.org"]
        #expect(!work.matches(chat("bob@x.org", groups: ["Work"])))
    }
}

struct PeopleDirectoryTests {
    @Test func theTextsShapePicksTheField() {
        #expect(PeopleDirectory.shape("38001010000") == .code)
        #expect(PeopleDirectory.shape("+372 5555 1234") == .phone)
        #expect(PeopleDirectory.shape("Mari Kask") == .name)
        #expect(PeopleDirectory.answers(fields: ["name", "phone"], text: "+372 (5555) 1234") == ["phone": ["+37255551234"]])
        #expect(PeopleDirectory.answers(fields: ["name", "phone"], text: "38001010000") == ["name": ["38001010000"]], "no code field: asked as a name")
        #expect(PeopleDirectory.answers(fields: ["user", "fn"], text: "mari") == ["fn": ["mari*"]], "vjud matches a start with a star")
    }
}

struct ResolvedAddressTests {
    @Test func aMatrixIDAsTheGatewayWritesIt() {
        #expect(ResolvedAddress.matrix("@alice:Matrix.org", gateway: "m.x.org") == "alice%matrix.org@m.x.org")
        #expect(ResolvedAddress.matrix("#room:matrix.org", gateway: "m.x.org") == nil)
        #expect(ResolvedAddress.matrix("@alice", gateway: "m.x.org") == nil)
        #expect(ResolvedAddress.matrix("@bad name:matrix.org", gateway: "m.x.org") == nil)
    }
}
