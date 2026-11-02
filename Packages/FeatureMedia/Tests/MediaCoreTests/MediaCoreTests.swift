import AnotherModels
import AnotherModelsFixtures
import Foundation
@testable import MediaCore
import Testing

private let chat = ChatID(account: Fixtures.account, jid: Fixtures.alice.jid)

struct MediaItemTests {
    @Test func aTabTakesItsOwnKinds() {
        var message = MessageItem(key: 1, sender: Fixtures.alice)
        message.attachments = [
            Attachment(kind: .image), Attachment(kind: .file), Attachment(kind: .video), Attachment(kind: .voice), Attachment(kind: .audio)
        ]
        #expect(MediaItem.items(of: [message], kind: .media).map(\.index) == [0, 2])
        #expect(MediaItem.items(of: [message], kind: .files).map(\.index) == [1])
        #expect(MediaItem.items(of: [message], kind: .voice).map(\.index) == [3, 4])
    }

    @Test func linksOnceWithoutTheSentencesEnd() throws {
        var message = MessageItem(key: 1, sender: Fixtures.alice, body: "See https://a.example/x, and (https://b.example/y). Again https://a.example/x!")
        message.links = [LinkPreview(url: try #require(URL(string: "https://b.example/y")), title: "B")]
        #expect(MediaItem.links(in: message).map(\.absoluteString) == ["https://b.example/y", "https://a.example/x"])
    }

    @Test func monthsCutWhereTheMonthChanges() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "UTC"))
        func item(_ text: String) throws -> MediaItem {
            let date = try Date(text, strategy: .iso8601)
            return MediaItem(message: MessageItem(key: Int64(date.timeIntervalSince1970 * 1_000_000), sender: Fixtures.alice), index: 0)
        }
        let items = try ["2026-11-02T10:00:00Z", "2026-11-01T00:00:00Z", "2026-10-31T23:59:00Z", "2026-09-15T12:00:00Z"].map(item)
        let months = MonthSection.months(items, calendar: calendar)
        #expect(months.map(\.items.count) == [2, 1, 1])
    }
}

@MainActor
struct MediaGalleryTests {
    @Test func pagesUntilTheEndAndEveryTabApart() async {
        let model = MediaGalleryModel(chat: chat, client: .fixture())
        await model.load()
        let media = model.counts[.media] ?? 0
        #expect(media > 24)
        #expect(model.shown.count == 24)
        while true {
            let before = model.shown.count
            await model.loadMore()
            if model.shown.count == before { break }
        }
        #expect(model.shown.count == media)
        #expect(zip(model.shown, model.shown.dropFirst()).allSatisfy { $0.date >= $1.date }, "newest first")

        await model.show(.links)
        #expect(model.shown.count == model.counts[.links])
        #expect(model.shown.allSatisfy { $0.link != nil })
    }
}

@MainActor
struct MediaViewerTests {
    @Test func openedFromTheChatItFindsItsPlace() async throws {
        let rows = Fixtures.gallery
        let message = try #require(rows.last { $0.attachments.first?.kind == .image })
        let model = MediaViewerModel(chat: chat, client: .fixture(), message: message, index: 0)
        #expect(model.items.count == 1)
        await model.locate()
        #expect(model.items.count == 24)
        #expect(model.current?.message.key == message.key)
        #expect(model.items.last?.message.key == message.key, "the newest picture is the last")
    }

    @Test func olderPagesComeNearTheOldest() async {
        let gallery = MediaGalleryModel(chat: chat, client: .fixture())
        await gallery.load()
        let model = MediaViewerModel(chat: chat, client: .fixture(), items: gallery.shown, selection: gallery.shown.last?.id)
        #expect(model.items.count == 24)
        await model.loadOlder(near: model.items[10].id)
        #expect(model.items.count == 24, "not yet near the oldest")
        await model.loadOlder(near: model.items[1].id)
        #expect(model.items.count > 24)
        #expect(zip(model.items, model.items.dropFirst()).allSatisfy { $0.date <= $1.date }, "oldest first")
    }
}
