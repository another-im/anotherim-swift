import Foundation
import XCTest
@testable import AnotherIM

/// Frame shapes of `TackyAPI` for calls, the media host, presence and the
/// registration media: what the backend is told and what its answer becomes.
final class TackyAPICallsTests: XCTestCase {
    private func makeAPI(_ reply: @escaping @Sendable (FakeTransport.SentFrame) -> JSONValue? = { _ in .null }) async throws -> (TackyAPI, FakeTransport) {
        let (backend, transport) = try await makeBackend()
        transport.answerRequests(reply)
        return (TackyAPI(backend: backend), transport)
    }

    func testACallIsStartedByRequestAndAnsweredByNotify() async throws {
        let (api, transport) = try await makeAPI { frame in
            frame.method == "start" ? JSONValue.string("sid-1") : [["sid": "sid-1", "peer": "bob@example.org", "state": "proposed"]]
        }
        let sid = try await api.callsStart("me@example.org", to: "bob@example.org", video: true)
        XCTAssertEqual(sid, "sid-1")
        XCTAssertEqual(transport.args("calls", "start"), ["acc": "me@example.org", "to": "bob@example.org", "video": 1])

        await api.callsAccept("me@example.org", sid: "sid-1")
        await api.callsReject("me@example.org", sid: "sid-2")
        await api.callsSetVideo("me@example.org", sid: "sid-1", on: false)
        XCTAssertNil(transport.last("calls", "accept")?.token, "a notify")
        XCTAssertEqual(transport.args("calls", "accept"), ["acc": "me@example.org", "sid": "sid-1"])
        XCTAssertEqual(transport.args("calls", "reject"), ["acc": "me@example.org", "sid": "sid-2", "reason": "decline"])
        XCTAssertEqual(transport.args("calls", "set_video")["on"], .number(0))

        let rows = try await api.callsList("me@example.org")
        XCTAssertEqual(rows.map(\.sid), ["sid-1"])
    }

    func testAPeerConnectionsAnswerCarriesItsOwnFieldsBesideTheTwoNamed() async throws {
        let (api, transport) = try await makeAPI()
        await api.mediaHostEvent(pc: "pc1", type: "iceCandidate", fields: ["candidate": "a=x", "mid": "0"])
        XCTAssertEqual(transport.args("media", "host_event"), ["pc": "pc1", "type": "iceCandidate", "candidate": "a=x", "mid": "0"])
    }

    func testOurPresenceIsReadAndSet() async throws {
        let (api, transport) = try await makeAPI { _ in ["show": "away"] }
        let own = try await api.presenceOwn("me@example.org")
        XCTAssertEqual(own["show"], "away")
        try await api.presenceSet("me@example.org", status: "out")
        XCTAssertEqual(transport.args("presence", "set"), ["acc": "me@example.org", "show": "available", "status": "out"])
    }

    func testTheStoresPendingMigrationIsCancelledAndTheSessionsSuspended() async throws {
        let (api, transport) = try await makeAPI()
        try await api.storageCancelPending()
        XCTAssertNotNil(transport.last("storage", "cancel_pending"))
        await api.connSuspend()
        await api.connSuspend("me@example.org")
        XCTAssertEqual(transport.calls("conn", "suspend").map(\.args), [[:], ["acc": "me@example.org"]])
    }

    func testRegistrationMediaThatIsNotBase64IsABadReply() async throws {
        let (api, _) = try await makeAPI { _ in "%%% not base64" }
        do {
            _ = try await api.registerMedia(token: "t", variable: "ocr")
            XCTFail("read bytes out of nothing")
        } catch {
            XCTAssertEqual(error as? TackyError, .badReply("registration media is not base64"))
        }
    }
}
