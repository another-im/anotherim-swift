import Foundation
import XCTest
@testable import AnotherIM

/// TackyAPI's push, OMEMO and connection, server capabilities and vCards.
extension TackyAPITests {
    // MARK: - Push (XEP-0357)

    func testPushSetTargetNamesOneModulePerTokenAndCallPushOnThePushKitOne() async throws {
        let (api, transport) = try await makeAPI()
        await api.pushSetTarget(
            "ann@example.org", serviceJID: AppPushConfiguration.serviceJID, node: "a1b2",
            options: AppPushConfiguration.registrationOptions(voIP: false, encryptionPublicKey: "KEY=")
        )
        await api.pushSetTarget(
            "ann@example.org", serviceJID: AppPushConfiguration.serviceJID, node: "c3d4",
            options: AppPushConfiguration.registrationOptions(voIP: true, encryptionPublicKey: "KEY=")
        )

        let frames = transport.calls("push", "set_target")
        XCTAssertEqual(frames.count, 2)
        let apns = try XCTUnwrap(frames.first)
        XCTAssertNil(apns.token)
        XCTAssertEqual(
            apns.args,
            [
                "acc": "ann@example.org", "serviceJid": "push.another.im", "node": "a1b2",
                "options": ["apushEncryptionPublicKey": "KEY=", "pushModule": .string(AppPushConfiguration.pushModule)]
            ]
        )
        XCTAssertTrue(apns.args["options"]["apushCalls"].isNull, "the APNs token takes messages only")

        let pushKit = try XCTUnwrap(frames.last)
        XCTAssertNil(pushKit.token)
        XCTAssertEqual(
            pushKit.args,
            [
                "acc": "ann@example.org", "serviceJid": "push.another.im", "node": "c3d4",
                "options": [
                    "apushEncryptionPublicKey": "KEY=", "pushModule": .string(AppPushConfiguration.voipPushModule),
                    "apushCalls": "only"
                ]
            ]
        )

        // A module has one APNs topic and one delivery class, so the two
        // tokens never share one; the PushKit token's is the `voip` module,
        // which mod_apush sends calls only.
        XCTAssertNotEqual(apns.args["options"]["pushModule"], pushKit.args["options"]["pushModule"])
        XCTAssertTrue(["anotherimIOSdev", "anotherimIOSprod"].contains(apns.args["options"]["pushModule"].stringValue))
        XCTAssertTrue(["anotherimIOSVoipdev", "anotherimIOSVoipprod"].contains(pushKit.args["options"]["pushModule"].stringValue))
    }

    func testPushRemoveTargetNamesTheTokenAloneBecauseTheBackendKeysTargetsByNode() async throws {
        let (api, transport) = try await makeAPI()
        await api.pushRemoveTarget("ann@example.org", serviceJID: AppPushConfiguration.serviceJID, node: "c3d4")
        let frame = try XCTUnwrap(transport.last("push", "remove_target"))
        XCTAssertNil(frame.token)
        XCTAssertEqual(frame.args, ["acc": "ann@example.org", "serviceJid": "push.another.im", "node": "c3d4"])
    }

    // MARK: - OMEMO and connection

    func testOmemoSetEnabledSendsValueAsZeroOrOne() async throws {
        let (api, transport) = try await makeAPI()
        await api.omemoSetEnabled("ann@example.org", jid: "reed@example.org", enabled: true)
        let on = try XCTUnwrap(transport.last("omemo", "set_enabled"))
        XCTAssertNil(on.token)
        XCTAssertEqual(on.args, ["acc": "ann@example.org", "jid": "reed@example.org", "value": 1])
        XCTAssertEqual(on.args["value"], .number(1))

        await api.omemoSetEnabled("ann@example.org", jid: "reed@example.org", enabled: false)
        XCTAssertEqual(transport.last("omemo", "set_enabled")?.args["value"], .number(0))
    }

    func testConnSetActiveSendsActiveAsZeroOrOne() async throws {
        let (api, transport) = try await makeAPI()
        await api.connSetActive(false)
        XCTAssertEqual(transport.last("conn", "set_active")?.args, ["active": 0])
        await api.connSetActive(true, acc: "ann@example.org")
        XCTAssertEqual(transport.last("conn", "set_active")?.args, ["active": 1, "acc": "ann@example.org"])
    }

    func testAvatarDataDecodesBase64AndRefusesWhatIsNot() async throws {
        let (api, transport) = try await makeAPI()
        transport.answerRequests { _ in "AQID" }
        let data = try await api.avatarData("ann@example.org", hash: "abc")
        XCTAssertEqual(data, Data([1, 2, 3]))
        XCTAssertEqual(transport.last("avatar", "data")?.args, ["acc": "ann@example.org", "hash": "abc"])

        transport.answerRequests { _ in .null }
        do {
            _ = try await api.avatarData("ann@example.org", hash: "abc")
            XCTFail("a null reply is not bytes")
        } catch {
            XCTAssertEqual(error as? TackyError, .badReply("avatar data is not base64"))
        }
    }

    func testAvatarPublishSendsAPngAloneAndAPngBesideAnotherType() async throws {
        let (api, transport) = try await makeAPI()
        transport.answerRequests { _ in "" }
        try await api.avatarPublish("ann@example.org", data: Data([1, 2, 3]), width: 128, height: 128)
        let png = try XCTUnwrap(transport.last("avatar", "publish"))
        XCTAssertNotNil(png.token)
        XCTAssertEqual(png.args, ["acc": "ann@example.org", "data": "AQID", "type": "image/png", "width": 128, "height": 128])
        XCTAssertNil(png.args.objectValue["png"])

        // libtacky refuses a JPEG without its PNG; the PNG rides as base64.
        try await api.avatarPublish(
            "ann@example.org", data: Data([4, 5, 6]), type: "image/jpeg", png: Data([1, 2, 3]), width: 128, height: 128
        )
        let jpeg = try XCTUnwrap(transport.last("avatar", "publish"))
        XCTAssertEqual(jpeg.args["type"], "image/jpeg")
        XCTAssertEqual(jpeg.args["data"], "BAUG")
        XCTAssertEqual(jpeg.args["png"], "AQID")
    }

    // MARK: - Server capabilities

    func testCapsSoftwareVersionReadsTheReplyAndThrowsARefusal() async throws {
        let (api, transport) = try await makeAPI()
        transport.answerRequests { _ in ["name": "Prosody", "version": "13.0", "os": "Linux"] }
        let version = try await api.capsSoftwareVersion("ann@example.org", to: "example.org")
        XCTAssertEqual(version.name, "Prosody")
        XCTAssertEqual(version.version, "13.0")
        XCTAssertEqual(version.os, "Linux")
        let frame = try XCTUnwrap(transport.last("caps", "software_version"))
        XCTAssertNotNil(frame.token)
        XCTAssertEqual(frame.args, ["acc": "ann@example.org", "to": "example.org"])

        // No `error` field any more: a server that refuses is an error reply.
        transport.onSend = { [weak transport] frame in
            guard let token = frame.token else { return }
            transport?.fail(token, "service-unavailable")
        }
        do {
            _ = try await api.capsSoftwareVersion("ann@example.org", to: "example.org")
            XCTFail("a refusal should have thrown")
        } catch {
            XCTAssertEqual(error as? TackyError, .backend("service-unavailable"))
        }
    }

    // MARK: - vCards

    func testVcardFetchReadsTheNameFieldsOfAWholeCard() async throws {
        let (api, transport) = try await makeAPI()
        transport.answerRequests { _ in
            [
                "fn": "Reed Richards", "given": "Reed", "family": "Richards", "nickname": "reed",
                "email": ["reed@example.org", "r@work.example"], "tel": ["+372 555 0100"],
                "url": "", "org": "", "orgunit": "", "title": "", "role": "", "bday": "", "desc": ""
            ]
        }
        let card = try await api.vcardFetch("ann@example.org", jid: "reed@example.org")
        XCTAssertEqual(card.fullName, "Reed Richards")
        XCTAssertEqual(card.given, "Reed")
        XCTAssertEqual(card.family, "Richards")
        XCTAssertEqual(card.nickname, "reed")
        XCTAssertTrue(card.fetched)
        XCTAssertEqual(transport.last("vcard", "fetch")?.args, ["acc": "ann@example.org", "jid": "reed@example.org"])

        // A card without a name reads as empty fields, not as a failure.
        transport.answerRequests { _ in ["email": [], "tel": []] }
        let empty = try await api.vcardFetch("ann@example.org", jid: "lena@example.org")
        XCTAssertEqual(empty.fullName, "")
        XCTAssertEqual(empty.nickname, "")
    }
}
