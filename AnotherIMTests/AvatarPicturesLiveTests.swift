import AnotherComponents
import Foundation
import XCTest
@testable import AnotherIM

/// A 1×1 PNG, as `avatar data` sends the bytes.
private let onePixel = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII="

/// `AvatarPictures.live` and `AvatarRevision`: a picture is asked for, drawn
/// once its bytes are here, and every change of the layer moves the revision.
@MainActor
final class AvatarPicturesLiveTests: XCTestCase {
    private let me = "me@example.org"

    func testAPictureIsAskedForOnceAndDrawnWhenItsBytesArrive() async throws {
        let answers = Answers()
        answers["avatar data"] = .string(onePixel)
        let (env, transport, _) = try await liveEnvironment(answers)
        env.avatars.start()
        await settle()
        let pictures = AvatarPictures.live(env)

        XCTAssertNil(pictures.image(me, "alice@example.org"), "nothing yet")
        XCTAssertNil(pictures.image("", "alice@example.org"), "no account")
        XCTAssertNil(pictures.image(me, ""), "no address")

        await pictures.request(me, "alice@example.org")
        await pictures.request(me, "alice@example.org")
        await pictures.request("", "alice@example.org")
        await pictures.request(me, "not an address")
        XCTAssertEqual(transport.calls("avatar", "visible").map { $0.args["jid"].stringValue }, ["alice@example.org"], "once, and only for an address")

        let hash = UUID().uuidString
        transport.emit("avatar", "Update", acc: me, ["jid": "alice@example.org", "hash": .string(hash)])
        let account = me
        await waitUntil { @MainActor in pictures.image(account, "alice@example.org") != nil }
        XCTAssertEqual(transport.args("avatar", "data")["hash"].stringValue, hash)
        XCTAssertNil(pictures.image(me, "club@conference.example.org?join"), "a room has none of alice's")
    }

    func testEveryChangeOfTheLayerMovesTheRevision() async throws {
        let (env, transport, _) = try await liveEnvironment()
        env.avatars.start()
        await settle()
        let revision = AvatarRevision(env.avatars)
        XCTAssertEqual(revision.count, 0)

        transport.emit("avatar", "Progress", acc: me, ["message": "uploading"])
        await waitUntil { @MainActor in revision.count >= 1 }
    }
}
