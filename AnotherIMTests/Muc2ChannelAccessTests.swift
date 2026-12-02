@testable import AnotherIM
import XCTest

final class Muc2ChannelAccessTests: XCTestCase {
    private let editors = "https://club.example/hats#editors"

    func testEachPresetIsReadBackAndAnythingElseIsCustom() {
        for preset in [Muc2AccessPreset.open, .announcements, .private] {
            XCTAssertEqual(Muc2AccessPreset.of(preset.entries())?.preset, preset)
        }
        let gated = Muc2AccessPreset.of(Muc2AccessPreset.hats.entries(hat: editors))
        XCTAssertEqual(gated?.preset, .hats)
        XCTAssertEqual(gated?.hat, editors)
        let wire = Muc2AccessPreset.announcements.entries().map {
            TackyTypes.MuxOverwrite(allow: $0.allow ?? [], deny: $0.deny ?? [], hat: $0.hat, jid: "", until: 0)
        }
        XCTAssertEqual(Muc2AccessPreset.of(wire)?.preset, .announcements, "until 0 is never, as the wire sends it")
        let odd = [TackyTypes.MuxOverwrite(deny: ["send"], hat: Muc2AccessPreset.everyone)]
        XCTAssertNil(Muc2AccessPreset.of(odd))
    }

    func testAChangeClearsTheHatsThePresetNoLongerNamesButNotAMembersOwnOrATimedOne() {
        let have = Muc2AccessPreset.hats.entries(hat: editors)
            + [TackyTypes.MuxOverwrite(deny: ["send"], jid: "eve@example.org"), TackyTypes.MuxOverwrite(deny: ["send"], hat: "x", until: 5)]
        let change = Muc2AccessPreset.change(from: have, to: .announcements)
        XCTAssertEqual(change.compactMap(\.hat), [Muc2AccessPreset.everyone, Muc2AccessPreset.moderator, editors])
        XCTAssertEqual(change.last?.allow, [])
        XCTAssertEqual(change.last?.deny, [])
    }
}
