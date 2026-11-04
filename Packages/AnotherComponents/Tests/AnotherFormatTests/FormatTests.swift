import AnotherFormat
import Foundation
import Testing

struct NamesTests {
    /// The tones these JIDs have always had; a change here recolours people.
    @Test func avatarIndexKeepsItsHash() {
        #expect(avatarIndex(of: "alice@example.org", count: 10) == 9)
        #expect(avatarIndex(of: "bob@example.org", count: 10) == 2)
        #expect(avatarIndex(of: "room@conference.example.org", count: 10) == 6)
        #expect(avatarIndex(of: "", count: 10) == 7)
        #expect(avatarIndex(of: "юля@пример.рф", count: 10) == 5)
    }

    @Test func initialsTakeTwoWords() {
        #expect(initials(of: "Ann Lee") == "AL")
        #expect(initials(of: "ann lee smith") == "AL")
        #expect(initials(of: "alice@example.org") == "A")
        #expect(initials(of: "jean-luc@x") == "JL")
        #expect(initials(of: "Юрий") == "Ю")
        #expect(initials(of: "") == "")
    }

    @Test func badgeCapsAt99() {
        #expect(badgeText(7) == "7")
        #expect(badgeText(99) == "99")
        #expect(badgeText(100) == "99+")
    }

    @Test func fingerprintsGroupByEight() {
        #expect(fingerprintGroups("05AB:CD12 3456789a bc") == ["05abcd12", "3456789a", "bc"])
        #expect(fingerprintGroups("") == [])
    }

    @Test func fileSymbols() {
        #expect(fileSymbol(mime: "image/jpeg") == "photo")
        #expect(fileSymbol(mime: "video/mp4") == "film")
        #expect(fileSymbol(mime: "audio/ogg") == "waveform")
        #expect(fileSymbol(mime: "application/pdf") == "doc.richtext")
        #expect(fileSymbol(mime: "application/zip") == "doc.zipper")
        #expect(fileSymbol(mime: "text/plain") == "doc.text")
        #expect(fileSymbol(mime: "application/octet-stream") == "doc")
    }
}

struct TimeTests {
    static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "en_US")
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .gmt
        return calendar
    }()
    let text = TimeText(calendar: calendar)
    /// Sunday, 1 November 2026, 12:00 UTC.
    let now = Date(timeIntervalSince1970: 1_793_534_400)

    func ago(days: Double, hours: Double = 0) -> Date {
        now.addingTimeInterval(-(days * 86_400 + hours * 3600))
    }

    @Test func clockFollowsTheLocale() {
        #expect(text.clock(now) == "12:00\u{202F}PM" || text.clock(now) == "12:00 PM")
        var russian = Self.calendar
        russian.locale = Locale(identifier: "ru_RU")
        #expect(TimeText(calendar: russian).clock(now) == "12:00")
    }

    @Test func stamp() {
        #expect(text.stamp(ago(days: 0, hours: 2), now: now) == text.clock(ago(days: 0, hours: 2)))
        #expect(text.stamp(ago(days: 1), now: now) == "Yesterday")
        #expect(text.stamp(ago(days: 3), now: now) == "Thu")
        #expect(text.stamp(ago(days: 30), now: now) == "Oct 2")
        #expect(text.stamp(ago(days: 400), now: now) == "Sep 27, 2025")
    }

    @Test func dayLabel() {
        #expect(text.dayLabel(now, now: now) == "Today")
        #expect(text.dayLabel(ago(days: 1), now: now) == "Yesterday")
        #expect(text.dayLabel(ago(days: 3), now: now) == "Thursday")
        #expect(text.dayLabel(ago(days: 30), now: now) == "October 2")
        #expect(text.dayLabel(ago(days: 400), now: now) == "September 27, 2025")
    }

    @Test func lastSeen() {
        #expect(text.lastSeen(now.addingTimeInterval(-300), now: now) == "5 minutes ago")
    }

    @Test func durations() {
        #expect(duration(7.9) == "0:07")
        #expect(duration(754) == "12:34")
        #expect(duration(3723) == "1:02:03")
        #expect(duration(-3) == "0:00")
    }
}

struct OggOpusTests {
    @Test func packetsGoInAndComeBackWithTheirLength() throws {
        // 20 ms SILK frames (config 1, one frame each) and one long packet past a lacing value.
        let packets = (0 ..< 120).map { index in Data([0x08] + Array(repeating: UInt8(index % 251), count: index == 7 ? 600 : 40)) }
        let file = OggOpus.file(packets: packets, preSkip: 312)
        #expect(file.starts(with: Data("OggS".utf8)))
        let back = try #require(OggOpus.packets(file))
        #expect(back.preSkip == 312)
        #expect(back.packets == packets)
        #expect(OggOpus.samples(Data([0x08])) == 960)
        #expect(OggOpus.samples(Data([0xFC, 0x02])) == 960, "CELT 20 ms, code 3, two frames of 10 ms")
    }
}

struct FormWordsTests {
    @Test func aFieldKindIsReadFromItsWireWordAndAnUnknownOneIsText() {
        let words = ["fixed", "boolean", "text-multi", "jid-multi", "list-single", "list-multi", "text-private", "jid-single", "hidden", "text-single", "strange"]
        #expect(words.map { FormField.Kind($0) } == [.fixed, .boolean, .textMulti, .jidMulti, .listSingle, .listMulti, .textPrivate, .jidSingle, .hidden, .text, .text])
    }

    @Test func onlyTheMultiKindsTakeSeveralValues() {
        #expect([FormField.Kind.textMulti, .jidMulti, .listMulti].allSatisfy { $0.isMulti })
        #expect(![FormField.Kind.listSingle, .text, .boolean].contains { $0.isMulti })
    }

    @Test func aFieldIsKnownByItsVariable() {
        #expect(FormField(variable: "username", kind: .text).id == "username")
    }

    @Test func aMuteLastsItsSecondsAndForeverHasNone() {
        #expect(MuteDuration.allCases.map(\.seconds) == [3600, 28800, 86400, nil])
    }
}
