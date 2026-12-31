import Foundation
import XCTest
@testable import AnotherIM

/// a message is rung for once: what `notify <Notify>` tells in one go is one notice a chat, and what a push or a
/// sealed notice told of already rings no more
extension LocalNoticesTests {
    /// an hour ago: what is kept of the told is what is recent (`AppToldMirror.kept`)
    private static let base = Int(Date().timeIntervalSince1970) - 3600

    private struct Gathering {
        let center: FakeCenter
        let transport: FakeTransport
        let notices: LocalNotices
    }

    private func gathering(pushed: AppToldMirror = AppToldMirror()) async throws -> Gathering {
        let started = try await launch()
        notices = started.notices
        started.notices.burst = .milliseconds(60)
        var keeper = ToldKeeper.memory
        keeper.pushed = { pushed }
        started.notices.keeper = keeper
        return Gathering(center: started.center, transport: started.transport, notices: started.notices)
    }

    private func told(_ transport: FakeTransport, _ offset: Int, jid: String = "ann@example.org", _ extra: TackyArgs = [:]) {
        var args: TackyArgs = [
            "body": .string("message \(offset)"), "id": .string("m\(offset)"), "server_id": .string("a\(offset)"),
            "timestamp": .number(Double(Self.base + offset) * 1_000_000)
        ]
        args.merge(extra) { _, new in new }
        notify(transport, jid: jid, args)
    }

    private func gathered(_ center: FakeCenter) async {
        try? await Task.sleep(for: .milliseconds(250))
        await settle()
    }

    func testACatchUpsMessagesOfAChatAreOneNoticeThatRingsOnce() async throws {
        let rig = try await gathering()
        let (center, transport) = (rig.center, rig.transport)
        for offset in 1 ... 8 { told(transport, offset) }
        await gathered(center)
        XCTAssertEqual(center.posted.count, 1, "the tester's phone posted 8 to 10 a chat, each with its sound")
        XCTAssertEqual(center.posted.first?.body, "message 8", "the newest one's words")
        XCTAssertEqual(center.posted.first?.ids, ["m8", "a8"])
        XCTAssertEqual(center.posted.first?.sound, true)
        XCTAssertEqual(center.posted.first?.isRepeat, false)
    }

    func testTheChatsOfOneBurstRingOnce() async throws {
        let rig = try await gathering()
        let (center, transport) = (rig.center, rig.transport)
        told(transport, 30, jid: "bob@example.org")
        told(transport, 10)
        told(transport, 20, jid: "eve@example.org")
        told(transport, 11)
        await gathered(center)
        XCTAssertEqual(center.posted.map(\.thread), ["me@example.org|ann@example.org", "me@example.org|eve@example.org", "me@example.org|bob@example.org"])
        XCTAssertEqual(center.posted.map(\.sound), [false, false, true], "one sound, at the newest")
        XCTAssertEqual(center.shown.count, 3, "and every chat has its notice")
    }

    func testWhatAPushToldOfAndThePersonPutAwayIsNotToldAgain() async throws {
        var pushed = AppToldMirror()
        pushed.note(thread, at: Date(timeIntervalSince1970: Double(Self.base + 100)))
        let rig = try await gathering(pushed: pushed)
        let (center, transport) = (rig.center, rig.transport)
        for offset in 91 ... 99 { told(transport, offset) }
        await gathered(center)
        XCTAssertTrue(center.posted.isEmpty, "the push rang for them; its notice was cleared, and nothing brings it back")
    }

    func testWhatAPushToldOfIsNamedInItsNoticeWithoutASoundOrABanner() async throws {
        var pushed = AppToldMirror()
        pushed.note(thread, at: Date(timeIntervalSince1970: Double(Self.base + 100)))
        let rig = try await gathering(pushed: pushed)
        let (center, transport) = (rig.center, rig.transport)
        center.shown = [AppNoticeFold.Delivered(identifier: "q3Jx0Lw2c9yTgk1vR8mN5A", thread: thread, ids: ["m99", "a99"], isLocal: false)]
        for offset in 91 ... 99 { told(transport, offset) }
        await gathered(center)
        XCTAssertEqual(center.posted.count, 1)
        XCTAssertEqual(center.posted.first?.body, "message 99")
        XCTAssertEqual(center.posted.first?.sound, false)
        XCTAssertEqual(center.posted.first?.isRepeat, true, "into the list, no banner in front")
        XCTAssertEqual(center.removed, ["q3Jx0Lw2c9yTgk1vR8mN5A"], "one notice for the chat")
    }

    func testAMessageNewerThanThePushIsStillTold() async throws {
        var pushed = AppToldMirror()
        pushed.note(thread, at: Date(timeIntervalSince1970: Double(Self.base + 100)))
        let rig = try await gathering(pushed: pushed)
        let (center, transport) = (rig.center, rig.transport)
        told(transport, 95)
        told(transport, 160)
        await gathered(center)
        XCTAssertEqual(center.posted.count, 1)
        XCTAssertEqual(center.posted.first?.body, "message 160")
        XCTAssertEqual(center.posted.first?.sound, true, "no push told of this one")
        XCTAssertEqual(center.posted.first?.isRepeat, false)
    }

    private func connected(_ transport: FakeTransport) async {
        transport.emit("conn", "State", ["acc": "me@example.org", "state": "connected"])
        await settle()
    }

    /// a push, the app opened and online 2.5 s later, and the peer's next message 3 s after that
    func testAMessageThatComesOnceTheAccountIsOnlineRingsThoughAPushCameJustBefore() async throws {
        let now = Date()
        let push = now.addingTimeInterval(-2.5)
        var pushed = AppToldMirror()
        pushed.note(thread, at: push)
        for isUp in [false, true] {
            let rig = try await gathering(pushed: pushed)
            let (center, transport) = (rig.center, rig.transport)
            if isUp { center.shown = [AppNoticeFold.Delivered(identifier: "p", thread: thread, ids: ["m0", "a0"], isLocal: false, date: push)] }
            await connected(transport)
            told(transport, 1, ["timestamp": .number((now.timeIntervalSince1970 + 3) * 1_000_000)])
            await gathered(center)
            XCTAssertEqual(center.posted.map(\.sound), [true], "the server sends no push for it, the push's notice up: \(isUp)")
            XCTAssertEqual(center.posted.map(\.isRepeat), [false])
        }
    }

    func testWhatAPushToldOfJustBeforeTheAccountCameOnlineStaysQuiet() async throws {
        let now = Date()
        var pushed = AppToldMirror()
        pushed.note(thread, at: now.addingTimeInterval(-4))
        let rig = try await gathering(pushed: pushed)
        await connected(rig.transport)
        // two seconds later than the push by the server's clock
        told(rig.transport, 1, ["timestamp": .number((now.timeIntervalSince1970 - 2) * 1_000_000)])
        await gathered(rig.center)
        XCTAssertTrue(rig.center.posted.isEmpty)
    }

    /// the server pushes for a session it holds as online while the phone is away
    func testAPushThatCameWhileTheSessionWasOnlineKeepsItsLead() async throws {
        let rig = try await gathering()
        await connected(rig.transport)
        let push = Date()
        var pushed = AppToldMirror()
        pushed.note(thread, at: push)
        var keeper = ToldKeeper.memory
        keeper.pushed = { pushed }
        rig.notices.keeper = keeper
        // the same session said again moves nothing
        await connected(rig.transport)
        told(rig.transport, 1, ["timestamp": .number((push.timeIntervalSince1970 + 5) * 1_000_000)])
        await gathered(rig.center)
        XCTAssertTrue(rig.center.posted.isEmpty)
    }

    func testAPushOfAnotherChatTellsNothingOfThisOne() async throws {
        var pushed = AppToldMirror()
        pushed.note("me@example.org|bob@example.org", at: Date(timeIntervalSince1970: Double(Self.base + 100)))
        let rig = try await gathering(pushed: pushed)
        let (center, transport) = (rig.center, rig.transport)
        told(transport, 95)
        await gathered(center)
        XCTAssertEqual(center.posted.map(\.sound), [true])
    }

    func testWhatASealedNoticeToldOfRingsNoMoreWhenTheMessagesOpen() async throws {
        let rig = try await gathering()
        let (center, transport) = (rig.center, rig.transport)
        let stamp = Double(Self.base + 50) * 1_000_000
        transport.emit("notify", "Sealed", [
            "acc": "me@example.org", "chat": "ann@example.org", "kind": "chat", "encrypted": true, "silent": false,
            "timestamp": .number(stamp), "id": "m50", "server_id": "a50"
        ])
        await waitUntil { await MainActor.run { center.posted.count == 1 } }
        XCTAssertEqual(center.posted.first?.sound, true)

        // the messages open, the account reads its archive, and libtacky tells of the same message by its words
        told(transport, 50)
        await gathered(center)
        XCTAssertEqual(center.posted.count, 2)
        XCTAssertEqual(center.posted.last?.body, "message 50")
        XCTAssertEqual(center.posted.last?.sound, false)
        XCTAssertEqual(center.posted.last?.isRepeat, true)

        // and once more with the notice put away: nothing
        center.shown = []
        told(transport, 50)
        await gathered(center)
        XCTAssertEqual(center.posted.count, 2)
    }

    func testTheSameMessageToldAgainBySealedNoticesRingsOnce() async throws {
        let rig = try await gathering()
        let (center, transport) = (rig.center, rig.transport)
        let sealed: TackyArgs = [
            "acc": "me@example.org", "chat": "ann@example.org", "kind": "chat", "encrypted": true, "silent": false,
            "timestamp": .number(Double(Self.base) * 1_000_000)
        ]
        transport.emit("notify", "Sealed", sealed)
        transport.emit("notify", "Sealed", sealed)
        await gathered(center)
        XCTAssertEqual(center.posted.map(\.sound), [true], "one notice for the two")
        // a session that began anew tells it once more: nothing
        transport.emit("notify", "Sealed", sealed)
        await gathered(center)
        XCTAssertEqual(center.posted.count, 1)
    }

    private func sealedRoom(_ transport: FakeTransport, _ offset: Int, room: String = "den@rooms.example.org") {
        transport.emit("notify", "Sealed", [
            "acc": "me@example.org", "chat": .string(room), "kind": "groupchat", "nick": "bob", "encrypted": false, "silent": false,
            "timestamp": .number(Double(Self.base + offset) * 1_000_000), "id": .string("m\(offset)"), "server_id": .string("a\(offset)")
        ])
    }

    /// a call's wake on the tester's phone: the server sent what it had queued for two rooms, three messages each,
    /// outside any archive walk, and each rang, though pushes had told of one room's
    func testWhatAServerHadQueuedComesSealedOutsideAWalkAndRingsOnceForWhatNoPushTold() async throws {
        var mutes = AppMuteMirror()
        mutes.setRooms(account: "me@example.org", ["den@rooms.example.org", "pub@rooms.example.org"])
        let started = try await launch(mirror: mutes)
        notices = started.notices
        started.notices.burst = .milliseconds(60)
        let (center, transport) = (started.center, started.transport)
        let den = "me@example.org|den@rooms.example.org"
        // the push for the den's newest is still up; the pub's messages no push told of
        center.shown = [AppNoticeFold.Delivered(identifier: "q3Jx0Lw2c9yTgk1vR8mN5A", thread: den, ids: ["m3", "a3"], isLocal: false, date: Date(timeIntervalSince1970: Double(Self.base + 4)))]
        for offset in 1 ... 3 {
            sealedRoom(transport, offset)
            sealedRoom(transport, offset, room: "pub@rooms.example.org")
        }
        await gathered(center)
        XCTAssertEqual(center.posted.map(\.thread), ["me@example.org|pub@rooms.example.org"], "one notice, and the push's own stays")
        XCTAssertEqual(center.posted.map(\.sound), [true])
        XCTAssertTrue(center.removed.isEmpty)
        XCTAssertEqual(center.posted.first?.ids, ["m3", "a3"])
    }

    /// every return to the front joins the rooms again, and a room sends its last messages each time
    func testARoomsHistorySentAgainAtEachJoinIsToldOnce() async throws {
        let rig = try await gathering()
        let (center, transport) = (rig.center, rig.transport)
        let room = "den@rooms.example.org?join"
        transport.emit("chatlist", "Item", ["acc": "me@example.org", "item": ["jid": .string(room), "kind": "room", "name": "Den", "nick": "me"]])
        await settle()
        for offset in 1 ... 10 { told(transport, offset, jid: room, ["nick": "bob"]) }
        await gathered(center)
        XCTAssertEqual(center.posted.count, 1, "a room no push ever told of: once, when its history is first seen")
        XCTAssertEqual(center.posted.first?.sound, true)

        // the next return, the notice still up: its place is kept, without a sound or a banner
        for offset in 1 ... 10 { told(transport, offset, jid: room, ["nick": "bob"]) }
        await gathered(center)
        XCTAssertEqual(center.posted.count, 2)
        XCTAssertEqual(center.posted.last?.sound, false)
        XCTAssertEqual(center.posted.last?.isRepeat, true)

        // and the one after, the notice put away: nothing at all
        center.shown = []
        for offset in 1 ... 10 { told(transport, offset, jid: room, ["nick": "bob"]) }
        await gathered(center)
        XCTAssertEqual(center.posted.count, 2)

        // until the room has something new
        for offset in 2 ... 11 { told(transport, offset, jid: room, ["nick": "bob"]) }
        await gathered(center)
        XCTAssertEqual(center.posted.count, 3)
        XCTAssertEqual(center.posted.last?.body.hasSuffix("message 11"), true)
        XCTAssertEqual(center.posted.last?.sound, true)
    }

    func testABurstThatGoesOnIsToldAtItsEndAndNoLaterThanItsLimit() async throws {
        let rig = try await gathering()
        let (center, transport) = (rig.center, rig.transport)
        rig.notices.burst = .milliseconds(120)
        rig.notices.burstLimit = .milliseconds(400)
        // a join's history, a message every 50 ms for longer than the limit
        for offset in 1 ... 12 {
            told(transport, offset)
            try await Task.sleep(for: .milliseconds(50))
        }
        try await Task.sleep(for: .milliseconds(300))
        await settle()
        XCTAssertTrue((2 ... 3).contains(center.posted.count), "one at the limit and one for the rest, not twelve: \(center.posted.count)")
    }

    func testAChatReadWhileItsMessagesAreGatheredIsToldNothing() async throws {
        let rig = try await gathering()
        let (center, transport) = (rig.center, rig.transport)
        told(transport, 1)
        told(transport, 2, jid: "bob@example.org")
        transport.emit("message", "OwnRead", ["acc": "me@example.org", "jid": "ann@example.org", "timestamp": .number(Double(Self.base + 5) * 1_000_000)])
        await gathered(center)
        XCTAssertEqual(center.posted.map(\.thread), ["me@example.org|bob@example.org"])
    }

    private func read(_ transport: FakeTransport, upTo offset: Int) {
        transport.emit("message", "OwnRead", ["acc": "me@example.org", "jid": "ann@example.org", "timestamp": .number(Double(Self.base + offset) * 1_000_000)])
    }

    func testAReadOfAnOlderMessageLeavesTheNewerOneItsNotice() async throws {
        let rig = try await gathering()
        let (center, transport) = (rig.center, rig.transport)
        told(transport, 1)
        await gathered(center)
        told(transport, 2)
        read(transport, upTo: 1)
        await gathered(center)
        XCTAssertEqual(center.posted.map(\.body), ["message 1", "message 2"])
        XCTAssertEqual(center.posted.map(\.sound), [true, true])
    }

    func testAReadAmongTheMessagesGatheredLeavesTheOnesAfterIt() async throws {
        let rig = try await gathering()
        let (center, transport) = (rig.center, rig.transport)
        told(transport, 1)
        told(transport, 2, ["quiet": true])
        read(transport, upTo: 1)
        await gathered(center)
        XCTAssertEqual(center.posted.map(\.body), ["message 2"])
        XCTAssertEqual(center.posted.map(\.sound), [false], "the one that would ring was read")
    }

    func testAReadOfAnOlderMessageLeavesWhatAWalkOwesForANewerOne() async throws {
        let rig = try await gathering()
        let (center, transport) = (rig.center, rig.transport)
        transport.emit("message", "CatchupStarted", ["acc": "me@example.org", "jid": ""])
        for (offset, peer) in [(2, "ann@example.org"), (3, "bob@example.org")] {
            transport.emit("notify", "Sealed", [
                "acc": "me@example.org", "chat": .string(peer), "kind": "chat", "encrypted": true, "silent": false,
                "timestamp": .number(Double(Self.base + offset) * 1_000_000), "id": .string("m\(offset)"), "server_id": .string("a\(offset)")
            ])
        }
        read(transport, upTo: 1)
        transport.emit("message", "OwnRead", ["acc": "me@example.org", "jid": "bob@example.org", "timestamp": .number(Double(Self.base + 3) * 1_000_000)])
        transport.emit("message", "CatchupDone", ["acc": "me@example.org", "jid": "", "count": 2])
        await gathered(center)
        XCTAssertEqual(center.posted.map(\.thread), [thread])
        XCTAssertEqual(center.posted.map(\.sound), [true])
    }

    func testAChatReadWhileTheOnesBeforeItAreToldIsToldNothing() async throws {
        let rig = try await gathering()
        let (center, transport) = (rig.center, rig.transport)
        told(transport, 1, jid: "bob@example.org")
        told(transport, 2)
        told(transport, 3, jid: "eve@example.org")
        center.whilePosting = { [weak center] in
            center?.whilePosting = nil
            self.read(transport, upTo: 2)
            await settle()
        }
        await gathered(center)
        XCTAssertEqual(center.posted.map(\.thread), ["me@example.org|bob@example.org", "me@example.org|eve@example.org"])
    }

    func testACorrectionOfAMessageToldLongAgoIsStillTold() async throws {
        let rig = try await gathering()
        let (center, transport) = (rig.center, rig.transport)
        told(transport, 10)
        await gathered(center)
        told(transport, 10, ["edited": true, "quiet": true, "body": "it is not"])
        await gathered(center)
        XCTAssertEqual(center.posted.count, 2)
        XCTAssertEqual(center.posted.last?.body, "Edited: it is not")
        XCTAssertEqual(center.posted.last?.sound, false)
        XCTAssertEqual(center.posted.last?.isRepeat, false, "news, though of an old message")
    }

    private func corrected(_ transport: FakeTransport, _ offset: Int) {
        told(transport, offset, ["edited": true, "quiet": true, "body": "it is not"])
    }

    /// libtacky's order for a message read already: the notice, then the read point where it was, then the row
    func testACorrectionOfAReadMessageIsToldThoughTheReadPointIsSaidAgainAfterIt() async throws {
        for isKnown in [false, true] {
            let rig = try await gathering()
            let (center, transport) = (rig.center, rig.transport)
            if isKnown { read(transport, upTo: 12) }
            corrected(transport, 10)
            read(transport, upTo: 12)
            await gathered(center)
            XCTAssertEqual(center.posted.map(\.body), ["Edited: it is not"], "the read point heard before: \(isKnown)")
            XCTAssertEqual(center.posted.map(\.sound), [false])
            XCTAssertEqual(center.posted.map(\.isRepeat), [false])
        }
    }

    func testCorrectionsOfTwoReadMessagesAreOneNotice() async throws {
        let rig = try await gathering()
        for offset in [9, 10] {
            corrected(rig.transport, offset)
            read(rig.transport, upTo: 12)
        }
        await gathered(rig.center)
        XCTAssertEqual(rig.center.posted.map(\.ids), [["m10", "a10"]])
    }

    func testAReadThatMovesThePointAfterACorrectionDropsIt() async throws {
        let rig = try await gathering()
        corrected(rig.transport, 10)
        read(rig.transport, upTo: 12)
        read(rig.transport, upTo: 13)
        await gathered(rig.center)
        XCTAssertTrue(rig.center.posted.isEmpty)
    }

    func testAReadPastAMessageStillUnreadDropsItsCorrection() async throws {
        let rig = try await gathering()
        read(rig.transport, upTo: 5)
        corrected(rig.transport, 10)
        read(rig.transport, upTo: 10)
        await gathered(rig.center)
        XCTAssertTrue(rig.center.posted.isEmpty, "a mention a correction made of a message not read yet")
    }

    func testAReadOfANewMessageDropsTheCorrectionGatheredWithIt() async throws {
        let rig = try await gathering()
        corrected(rig.transport, 10)
        told(rig.transport, 20)
        read(rig.transport, upTo: 20)
        await gathered(rig.center)
        XCTAssertTrue(rig.center.posted.isEmpty)
    }

    func testAReadWhileTheChatsBeforeItAreToldDropsACorrectionOnlyWhenThePointMoves() async throws {
        for (point, threads) in [(12, 2), (13, 1)] {
            let rig = try await gathering()
            let (center, transport) = (rig.center, rig.transport)
            told(transport, 1, jid: "bob@example.org")
            corrected(transport, 10)
            read(transport, upTo: 12)
            center.whilePosting = { [weak center] in
                center?.whilePosting = nil
                self.read(transport, upTo: point)
                await settle()
            }
            await gathered(center)
            XCTAssertEqual(center.posted.count, threads, "read up to \(point)")
        }
    }

    /// the list takes a chat's notices away for any word of its read point, a correction's too
    func testTheListsWithdrawalIsOverBeforeABurstIsTold() {
        XCTAssertLessThan(ChatsListViewModel.steadyGap, LocalNotices().burst)
    }

    func testWhatWasToldIsKeptAndReadBackByTheNextStart() async throws {
        let rig = try await gathering()
        let (center, transport, notices) = (rig.center, rig.transport, rig.notices)
        var kept = AppToldMirror()
        var keeper = ToldKeeper.memory
        keeper.save = { kept = $0 }
        notices.keeper = keeper
        told(transport, 40)
        await gathered(center)
        XCTAssertEqual(kept.told(thread), Date(timeIntervalSince1970: Double(Self.base + 40)))

        // a process started later, the notice long cleared: the archive's replay of the message rings nothing
        let later = try await launch()
        later.notices.burst = .milliseconds(60)
        var read = ToldKeeper.memory
        read.load = { kept }
        later.notices.keeper = read
        told(later.transport, 40)
        told(later.transport, 41)
        await gathered(later.center)
        XCTAssertEqual(later.center.posted.count, 1)
        XCTAssertEqual(later.center.posted.first?.body, "message 41", "only the new one is news")
        XCTAssertEqual(later.center.posted.first?.sound, true)
    }

    func testTheToldMirrorKeepsTheLatestAndLetsTheOldGo() {
        var mirror = AppToldMirror()
        let now = Date(timeIntervalSince1970: 2_000_000_000)
        XCTAssertTrue(mirror.note("a|b", at: now, now: now))
        XCTAssertFalse(mirror.note("a|b", at: now.addingTimeInterval(-5)), "an older word changes nothing")
        XCTAssertEqual(mirror.told("a|b"), now)
        let long = now.addingTimeInterval(-AppToldMirror.kept - 1)
        mirror.note("a|old", at: long, now: long)
        mirror.noteCall("call|a|b|s1", at: now)
        mirror.noteCall("call|a|b|s0", at: now.addingTimeInterval(-AppToldMirror.kept - 1))
        for index in 0 ..< AppToldMirror.mostChats + 20 { mirror.note("a|c\(index)", at: long, now: now.addingTimeInterval(Double(index))) }
        mirror.prune(now: now)
        XCTAssertNil(mirror.told("a|old"))
        XCTAssertEqual(mirror.chats.count, AppToldMirror.mostChats)
        XCTAssertNil(mirror.told("a|b"), "the oldest of too many")
        XCTAssertNotNil(mirror.told("a|c\(AppToldMirror.mostChats + 19)"))
        XCTAssertTrue(mirror.toldCall("call|a|b|s1"))
        XCTAssertFalse(mirror.toldCall("call|a|b|s0"))
    }

    /// an encrypted room on Quiet: the server cannot see the mention, so its push came without a sound
    func testAMentionASilentPushToldOfRingsOnceItsNoticeUpOrPutAway() async throws {
        let push = Date(timeIntervalSince1970: Double(Self.base + 100))
        var pushed = AppToldMirror()
        pushed.note(thread, at: push, rings: false)
        for isUp in [false, true] {
            let rig = try await gathering(pushed: pushed)
            let (center, transport) = (rig.center, rig.transport)
            if isUp { center.shown = [AppNoticeFold.Delivered(identifier: "p", thread: thread, ids: ["m99", "a99"], isLocal: false, date: push)] }
            told(transport, 99, ["mention": true, "quiet": true])
            await gathered(center)
            XCTAssertEqual(center.posted.map(\.sound), [true], "the push's notice up: \(isUp)")
            XCTAssertEqual(center.posted.map(\.isRepeat), [false])
            // the archive tells of it again: it rang
            center.shown = []
            told(transport, 99, ["mention": true, "quiet": true])
            await gathered(center)
            XCTAssertEqual(center.posted.count, 1)
        }
    }

    func testAQuietMessageASilentPushToldOfStaysQuiet() async throws {
        var pushed = AppToldMirror()
        pushed.note(thread, at: Date(timeIntervalSince1970: Double(Self.base + 100)), rings: false)
        let rig = try await gathering(pushed: pushed)
        told(rig.transport, 99, ["quiet": true])
        await gathered(rig.center)
        XCTAssertTrue(rig.center.posted.isEmpty)
    }

    func testAMentionAPushRangForStaysQuietThoughASilentPushCameAfter() async throws {
        var pushed = AppToldMirror()
        pushed.note(thread, at: Date(timeIntervalSince1970: Double(Self.base + 50)))
        pushed.note(thread, at: Date(timeIntervalSince1970: Double(Self.base + 100)), rings: false)
        let rig = try await gathering(pushed: pushed)
        told(rig.transport, 49, ["mention": true])
        await gathered(rig.center)
        XCTAssertTrue(rig.center.posted.isEmpty)
        told(rig.transport, 99, ["mention": true])
        await gathered(rig.center)
        XCTAssertEqual(rig.center.posted.map(\.sound), [true])
    }

    func testTheToldMirrorKeepsUpToWhenAChatWasRungFor() {
        var mirror = AppToldMirror()
        let at = Date(timeIntervalSince1970: 2_000_000_000)
        mirror.note("a|b", at: at, now: at)
        XCTAssertFalse(mirror.isSilent("a|b"))
        XCTAssertEqual(mirror.rang("a|b"), at)
        mirror.note("a|b", at: at.addingTimeInterval(5), rings: false, now: at)
        mirror.note("a|b", at: at.addingTimeInterval(9), rings: false, now: at)
        XCTAssertTrue(mirror.isSilent("a|b"))
        XCTAssertEqual(mirror.rang("a|b"), at, "the last that rang")
        XCTAssertEqual(mirror.told("a|b"), at.addingTimeInterval(9))
        mirror.note("a|b", at: at.addingTimeInterval(12), now: at)
        XCTAssertFalse(mirror.isSilent("a|b"))
        XCTAssertEqual(mirror.rang("a|b"), at.addingTimeInterval(12))
    }

    func testAnAccountRemovedLeavesNothingOfWhatWasToldOfIt() async throws {
        var mirror = AppToldMirror()
        for account in ["me@example.org", "me@example.org.uk"] {
            mirror.note("\(account)|ann@example.org", at: Date(), rings: false)
            mirror.noteCall("call|\(account)|ann@example.org|s1", at: Date())
        }
        let rig = try await gathering()
        var kept = mirror
        var forgotten: [String] = []
        var keeper = ToldKeeper.memory
        keeper.load = { mirror }
        keeper.save = { kept = $0 }
        let done = expectation(description: "both notes let the account go")
        keeper.forgetPushed = {
            forgotten.append($0)
            done.fulfill()
        }
        rig.notices.keeper = keeper
        rig.transport.emit("account", "Removed", ["acc": "me@example.org"])
        await fulfillment(of: [done], timeout: 5)
        XCTAssertEqual(forgotten, ["me@example.org"])
        XCTAssertEqual(Array(kept.chats.keys), ["me@example.org.uk|ann@example.org"])
        XCTAssertEqual(Array(kept.noted.keys), ["me@example.org.uk|ann@example.org"])
        XCTAssertEqual(Array(kept.rung.keys), ["me@example.org.uk|ann@example.org"])
        XCTAssertEqual(Array(kept.calls.keys), ["call|me@example.org.uk|ann@example.org|s1"])
    }

    func testAMessageUnreadForOverAMonthIsRungForOnceNotAtEachLaunch() async throws {
        var kept = AppToldMirror()
        var sounds: [Bool] = []
        for _ in 1 ... 3 {
            let rig = try await gathering()
            var keeper = ToldKeeper.memory
            keeper.load = { kept }
            keeper.save = { kept = $0 }
            rig.notices.keeper = keeper
            told(rig.transport, -31 * 24 * 3600)
            await gathered(rig.center)
            sounds += rig.center.posted.map(\.sound)
        }
        XCTAssertEqual(sounds, [true])
    }

    func testAToldMirrorFromBeforeItNotedWhenIsReadAndPrunedByTheMessagesTime() throws {
        let now = Date(timeIntervalSince1970: 2_000_000_000)
        var mirror = try JSONDecoder().decode(AppToldMirror.self, from: Data(#"{"chats":{"a|b":1999999000,"a|old":5},"calls":{"c":1999999000}}"#.utf8))
        mirror.prune(now: now)
        XCTAssertEqual(mirror.told("a|b"), Date(timeIntervalSince1970: 1_999_999_000))
        XCTAssertNil(mirror.told("a|old"))
        XCTAssertTrue(mirror.toldCall("c"))
        let again = try JSONDecoder().decode(AppToldMirror.self, from: JSONEncoder().encode(mirror))
        XCTAssertEqual(again, mirror)
    }

    func testAToldMirrorFromBeforeTheCallsIsRead() throws {
        let mirror = try JSONDecoder().decode(AppToldMirror.self, from: Data(#"{"chats":{"a|b":5}}"#.utf8))
        XCTAssertEqual(mirror.told("a|b"), Date(timeIntervalSince1970: 5))
        XCTAssertTrue(mirror.calls.isEmpty)
    }
}

/// a call that rang while the messages were closed: libtacky's call session tells of no missed call, so the app does
extension LocalNoticesTests {
    private func missed(_ transport: FakeTransport, sid: String = "s1") {
        transport.emit("notify", "MissedCall", ["acc": "me@example.org", "jid": "ann@example.org", "sid": .string(sid), "reason": "retracted", "timestamp": 1, "video": false])
    }

    func testACallThatRangAndWasNotAnsweredIsToldByTheApp() async throws {
        let started = try await launch()
        await started.notices.missedCall(account: "Me@example.org", jid: "ann@example.org/Phone", sid: "s1", video: false, name: "Ann Lee")
        let notice = try XCTUnwrap(started.center.posted.first)
        XCTAssertEqual(started.center.posted.count, 1)
        XCTAssertEqual(notice.identifier, "call|me@example.org|ann@example.org|s1", "the one libtacky's own word of it would have")
        XCTAssertEqual(notice.thread, thread)
        XCTAssertEqual(notice.title, "Ann Lee")
        XCTAssertEqual(notice.body, String(localized: "Calls.log.missed", defaultValue: "Missed call"))
        XCTAssertTrue(notice.sound)
    }

    func testAMissedCallIsToldOnceWhoeverSaysItFirst() async throws {
        let (center, transport) = try await start()
        let notices = try XCTUnwrap(notices)
        await notices.missedCall(account: "me@example.org", jid: "ann@example.org", sid: "s1", video: false, name: "")
        XCTAssertEqual(center.posted.map(\.title), ["ann"], "no row and no name: the address's local part")
        // the full session, when the messages open, tells of the same call
        missed(transport)
        missed(transport, sid: "s2")
        await waitUntil { await MainActor.run { center.posted.count == 2 } }
        await settle()
        XCTAssertEqual(center.posted.map(\.identifier), ["call|me@example.org|ann@example.org|s1", "call|me@example.org|ann@example.org|s2"])

        // and the other way round
        await notices.missedCall(account: "me@example.org", jid: "ann@example.org", sid: "s2", video: false, name: "")
        XCTAssertEqual(center.posted.count, 2)
    }

    func testAMissedCallTheCallEndPushLeftIsNotToldAgain() async throws {
        let started = try await launch()
        let identifier = "call|me@example.org|ann@example.org|s1"
        // left while the app was not running: only the notice says so
        started.center.shown = [AppNoticeFold.Delivered(identifier: identifier, thread: thread, ids: [], isLocal: true)]
        await started.notices.missedCall(account: "me@example.org", jid: "ann@example.org", sid: "s1", video: false, name: "")
        XCTAssertTrue(started.center.posted.isEmpty)

        // left by this process, and cleared since
        started.notices.missedCallTold("call|me@example.org|ann@example.org|s3")
        await started.notices.missedCall(account: "me@example.org", jid: "ann@example.org", sid: "s3", video: false, name: "")
        XCTAssertTrue(started.center.posted.isEmpty)
    }

    func testAMutedCallersMissedCallIsNotTold() async throws {
        var mirror = AppMuteMirror()
        mirror.set(account: "me@example.org", jid: "ann@example.org", until: "never")
        let started = try await launch(mirror: mirror)
        await started.notices.missedCall(account: "me@example.org", jid: "ann@example.org", sid: "s1", video: false, name: "")
        XCTAssertTrue(started.center.posted.isEmpty)

        var all = AppMuteMirror()
        all.setAll(seconds: nil, on: true)
        let silenced = try await launch(mirror: all)
        await silenced.notices.missedCall(account: "me@example.org", jid: "ann@example.org", sid: "s1", video: false, name: "")
        XCTAssertTrue(silenced.center.posted.isEmpty)
    }
}
