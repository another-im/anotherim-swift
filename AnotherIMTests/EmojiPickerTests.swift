import Foundation
import XCTest
@testable import AnotherIM

/// The reaction picker after anotherim-js (state/emoji.ts,
/// state/emoji-recents.ts, views/emoji-picker.ts): the bundled emoji and
/// their words, the skin tone, the search, the tabs, and the emoji picked
/// last, kept in the profile's settings.
final class EmojiPickerTests: XCTestCase {
    /// A few of the real file's emoji: a group of faces, a hand that takes
    /// a tone with its VS16, a family the rule gets wrong.
    static let emojiJSON = #"""
    {
        "version":"15.1",
        "groups":[{"key":"smileys","emoji":["😀","🐱","😹","☺️"]}, {"key":"people","emoji":["☝️","👍","🧑‍🤝‍🧑"]}],
        "tones":["☝️","👍","🧑‍🤝‍🧑"],
        "toneBases":[9757,128077],
        "toneVariants":{"🧑‍🤝‍🧑":["🧑🏻‍🤝‍🧑🏻","🧑🏼‍🤝‍🧑🏼","🧑🏽‍🤝‍🧑🏽","🧑🏾‍🤝‍🧑🏾","🧑🏿‍🤝‍🧑🏿"]}
    }
    """#
    static let wordsJSON = #"""
    {
        "😀":"Grinning face|face|grin","🐱":"cat face|cat|face|pet","😹":"cat with tears of joy|cat|face|joy",
        "☺️":"smiling face|relaxed","☝️":"index pointing up|finger|up","👍":"thumbs up|+1|hand|up"
    }
    """#

    private func catalog() throws -> EmojiCatalog {
        try EmojiCatalog(emoji: Data(Self.emojiJSON.utf8), words: Data(Self.wordsJSON.utf8))
    }

    // MARK: - The catalogue

    func testTheBundledDataLoadsEveryGroupWithWords() throws {
        let catalog = try XCTUnwrap(EmojiCatalog.bundled)
        XCTAssertEqual(catalog.groups.map(\.key), ["smileys", "people", "nature", "food", "travel", "activities", "objects", "symbols", "flags"])
        XCTAssertGreaterThan(catalog.groups.reduce(0) { $0 + $1.emoji.count }, 1800)
        for emoji in ChatReactionCatalog.quick {
            XCTAssertFalse(catalog.name(of: emoji).isEmpty, emoji)
        }
        XCTAssertEqual(catalog.search("thumbs").first, "👍")
    }

    func testToneGoesAfterEachBaseAndDropsItsVS16() throws {
        let catalog = try catalog()
        XCTAssertEqual(catalog.toned("👍", 0), "👍")
        XCTAssertEqual(catalog.toned("👍", 1), "👍🏻")
        XCTAssertEqual(catalog.toned("☝️", 5), "☝🏿")
        XCTAssertEqual(catalog.toned("🧑‍🤝‍🧑", 3), "🧑🏽‍🤝‍🧑🏽")
        // One that takes no tone stays as it is.
        XCTAssertEqual(catalog.toned("😀", 2), "😀")
    }

    func testSearchMatchesWordStartsAndPutsNameMatchesFirst() throws {
        let catalog = try catalog()
        XCTAssertEqual(catalog.search("cat"), ["🐱", "😹"])
        XCTAssertEqual(catalog.search("CAT JOY"), ["😹"])
        // At the start of a word only: "rin" is inside "grinning".
        XCTAssertEqual(catalog.search("rin"), [])
        // "up" is the thumb's keyword but the finger's name's word; neither name starts with it.
        XCTAssertEqual(catalog.search("up"), ["☝️", "👍"])
        XCTAssertEqual(catalog.search("index"), ["☝️"])
        XCTAssertEqual(catalog.search("  "), [])
    }

    func testAnEmojiTypedIntoTheSearchFindsItselfWithOrWithoutVS16() throws {
        let catalog = try catalog()
        XCTAssertEqual(catalog.search("☺"), ["☺️"])
        XCTAssertEqual(catalog.search("👍").first, "👍")
    }

    func testNameIsTheFirstWordAndATonedOneGoesByItsBase() throws {
        let catalog = try catalog()
        XCTAssertEqual(catalog.name(of: "👍"), "thumbs up")
        XCTAssertEqual(catalog.name(of: "👍🏾"), "thumbs up")
        XCTAssertEqual(catalog.name(of: "☝🏻"), "index pointing up")
        XCTAssertEqual(catalog.name(of: "🧑‍🤝‍🧑"), "")
    }

    func testSectionIsTheSearchTheClockOrAGroupInTheTone() throws {
        let catalog = try catalog()
        XCTAssertEqual(
            catalog.section(tab: "people", query: "", recents: ["😀"], tone: 1),
            EmojiSection(title: .group("people"), emoji: ["☝🏻", "👍🏻", "🧑🏻‍🤝‍🧑🏻"])
        )
        XCTAssertEqual(
            catalog.section(tab: EmojiRules.recentTab, query: "", recents: ["👍🏽", "😀"], tone: 1),
            EmojiSection(title: .recent, emoji: ["👍🏽", "😀"])
        )
        XCTAssertEqual(
            catalog.section(tab: "people", query: "thumbs", recents: [], tone: 2),
            EmojiSection(title: .search, emoji: ["👍🏼"])
        )
    }

    // MARK: - The tabs

    func testTheShownTabIsThePickedOneElseTheClockElseTheFirstGroup() {
        let groups = ["smileys", "people"]
        XCTAssertEqual(EmojiRules.shownTab(picked: nil, groups: groups, hasRecents: false), "smileys")
        XCTAssertEqual(EmojiRules.shownTab(picked: nil, groups: groups, hasRecents: true), EmojiRules.recentTab)
        XCTAssertEqual(EmojiRules.shownTab(picked: "people", groups: groups, hasRecents: true), "people")
        XCTAssertEqual(EmojiRules.shownTab(picked: EmojiRules.recentTab, groups: groups, hasRecents: false), "smileys")
        XCTAssertEqual(EmojiRules.shownTab(picked: "gone", groups: groups, hasRecents: false), "smileys")
    }

    // MARK: - The emoji picked last

    func testRememberingPutsTheEmojiFirstOnceAndKeepsThirtyTwo() {
        XCTAssertEqual(EmojiRules.remembering("👍", in: []), ["👍"])
        XCTAssertEqual(EmojiRules.remembering("😀", in: ["👍", "😀", "🐱"]), ["😀", "👍", "🐱"])
        let full = (0 ..< 40).map { "e\($0)" }
        let kept = EmojiRules.remembering("new", in: full)
        XCTAssertEqual(kept.count, EmojiRules.recentsMax)
        XCTAssertEqual(kept.first, "new")
        XCTAssertEqual(kept.last, "e30")
    }

    func testTheSettingsAreReadLeniently() {
        XCTAssertEqual(EmojiRules.recents(fromSetting: #"["👍","",3,"😀"]"#), ["👍", "😀"])
        XCTAssertEqual(EmojiRules.recents(fromSetting: ""), [])
        XCTAssertEqual(EmojiRules.recents(fromSetting: "{}"), [])
        XCTAssertEqual(EmojiRules.recents(fromSetting: EmojiRules.settingText(recents: ["😀", "👍"])), ["😀", "👍"])
        XCTAssertEqual(EmojiRules.tone(fromSetting: "3"), 3)
        XCTAssertEqual(EmojiRules.tone(fromSetting: "6"), 0)
        XCTAssertEqual(EmojiRules.tone(fromSetting: ""), 0)
        XCTAssertEqual(EmojiRules.tone(fromSetting: "x"), 0)
    }

    @MainActor
    func testThePreferencesReadOnceAndWriteTheWebsKeys() async throws {
        let (backend, transport) = try await makeBackend()
        let api = TackyAPI(backend: backend)
        transport.answerRequests { frame in
            let key = frame.args["key"]
            if key == "emoji_recents" { return #"["😀","👍"]"# }
            if key == "emoji_tone" { return "2" }
            return ""
        }
        let preferences = EmojiPreferences { api }
        // A pick before the read answers stays first.
        preferences.remember("🐱")
        await preferences.load()
        XCTAssertEqual(preferences.recents, ["🐱", "😀", "👍"])
        XCTAssertEqual(preferences.tone, 2)
        let reads = transport.calls("setting", "get").count
        await preferences.load()
        XCTAssertEqual(transport.calls("setting", "get").count, reads)

        preferences.remember("👍")
        XCTAssertEqual(preferences.recents, ["👍", "🐱", "😀"])
        await waitUntil { transport.calls("setting", "set").contains { $0.args["value"] == #"["👍","🐱","😀"]"# } }
        preferences.setTone(5)
        await waitUntil { transport.last("setting", "set")?.args == ["key": "emoji_tone", "value": "5"] }
        XCTAssertEqual(preferences.tone, 5)
    }
}
