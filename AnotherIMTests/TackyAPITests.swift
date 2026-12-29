import Foundation
import XCTest
@testable import AnotherIM

/// Frame shapes of `TackyAPI`: the two rules of README.md §4.5 (`acc` for
/// the account, `chat` under `message`), the integer-not-boolean fields, the
/// keys left out when their value is nil, base64 where bytes go.
final class TackyAPITests: XCTestCase {
    private func makeAPI() async throws -> (TackyAPI, FakeTransport) {
        let (backend, transport) = try await makeBackend()
        return (TackyAPI(backend: backend), transport)
    }

    // MARK: - Accounts

    func testAccountListEnabledOnlySendsTheIntegerOne() async throws {
        let (api, transport) = try await makeAPI()
        transport.answerRequests { _ in ["a@b", "c@d"] }

        let jids = try await api.accountList(enabledOnly: true)
        XCTAssertEqual(jids, ["a@b", "c@d"])

        let frame = try XCTUnwrap(transport.last("account", "list"))
        XCTAssertEqual(frame.args, ["enabled": 1])
        XCTAssertEqual(frame.args["enabled"], .number(1))
        XCTAssertNotEqual(frame.args["enabled"], .bool(true))
        XCTAssertTrue(frame.raw.hasPrefix(#"["account","list",{"enabled":1},"#), frame.raw)
        XCTAssertNotNil(frame.token)

        _ = try await api.accountList()
        XCTAssertEqual(transport.last("account", "list")?.args, [:])
    }

    func testAccountAddIsANotifyKeyedByAccAndLeavesUnsetFieldsOut() async throws {
        let (api, transport) = try await makeAPI()
        await api.accountAdd("ann@example.org", password: "secret")
        let frame = try XCTUnwrap(transport.last("account", "add"))
        XCTAssertNil(frame.token)
        XCTAssertEqual(frame.args, ["acc": "ann@example.org", "password": "secret"])
        XCTAssertTrue(frame.args["jid"].isNull)

        await api.accountAdd("ann@example.org", password: "secret", port: 5223, tls: "direct", websocketURL: "wss://x/ws")
        XCTAssertEqual(
            transport.last("account", "add")?.args,
            ["acc": "ann@example.org", "password": "secret", "port": 5223, "tls": "direct", "websocket_url": "wss://x/ws"]
        )
    }

    // MARK: - HTTP (TRANSFER.md §10)

    func testHttpUploadAndDownloadNameThePathTheAccountAndTheId() async throws {
        let (api, transport) = try await makeAPI()
        transport.answerRequests { frame in
            frame.method == "upload"
                ? ["status": 201, "body": "", "url": "https://up.example/s"]
                : ["status": 200, "size": 3, "url": "https://up.example/g", "path": "/tmp/x", "data": ""]
        }

        let up = try await api.httpUpload(
            id: "ios-1", url: "https://up.example/s", path: "/tmp/plain",
            headers: ["Authorization": "Bearer x"], contentType: "image/png", acc: "ann@example.org"
        )
        XCTAssertEqual(up.status, 201)
        XCTAssertEqual(
            transport.last("http", "upload")?.args,
            ["id": "ios-1", "url": "https://up.example/s", "path": "/tmp/plain", "type": "image/png",
                "headers": ["Authorization": "Bearer x"], "acc": "ann@example.org"]
                )

        let down = try await api.httpDownload(
            id: "ios-2", url: "https://up.example/g", path: "/tmp/x", maxBytes: 0, acc: "ann@example.org", automatic: true
        )
        XCTAssertEqual(down.path, "/tmp/x")
        // No cap is no key; an automatic fetch is the integer 1.
        XCTAssertEqual(
            transport.last("http", "download")?.args,
            ["id": "ios-2", "url": "https://up.example/g", "path": "/tmp/x", "acc": "ann@example.org", "auto": 1]
        )

        // The autofetch rule judges the sender, and a sticker by the stickers' switch.
        _ = try await api.httpDownload(
            id: "ios-3", url: "https://up.example/s", path: "/tmp/s", maxBytes: 0, acc: "ann@example.org",
            automatic: true, from: "bob@example.org", sticker: true
        )
        XCTAssertEqual(
            transport.last("http", "download")?.args,
            ["id": "ios-3", "url": "https://up.example/s", "path": "/tmp/s", "acc": "ann@example.org", "auto": 1,
                "from": "bob@example.org", "sticker": 1]
        )
        // A fetch the reader asked for names neither.
        _ = try await api.httpDownload(
            id: "ios-4", url: "https://up.example/s", path: "/tmp/s", maxBytes: 0, acc: "ann@example.org",
            automatic: false, from: "bob@example.org", sticker: true
        )
        XCTAssertEqual(
            transport.last("http", "download")?.args,
            ["id": "ios-4", "url": "https://up.example/s", "path": "/tmp/s", "acc": "ann@example.org"]
        )

        await api.httpCancel("ios-2")
        let cancel = try XCTUnwrap(transport.last("http", "cancel"))
        XCTAssertNil(cancel.token)
        XCTAssertEqual(cancel.args, ["id": "ios-2"])
    }

    func testTheBackendsTransferReasonsMapToTheAttachmentErrors() {
        XCTAssertEqual(TackyTransfers.mapped(.backend("too large")) as? AttachmentHTTPError, .tooLarge)
        XCTAssertEqual(TackyTransfers.mapped(.backend("cancelled")) as? AttachmentHTTPError, .cancelled)
        XCTAssertEqual(
            TackyTransfers.mapped(.backend("redirect refused: https://elsewhere.example/x")) as? AttachmentHTTPError,
            .refused
        )
        XCTAssertEqual(TackyTransfers.mapped(.backend("stalled")) as? AttachmentHTTPError, .failed("stalled"))
        XCTAssertEqual(TackyTransfers.mapped(.notRunning) as? TackyError, .notRunning)
    }

    // MARK: - Messages

    func testMessageSendKeysTheChatAsChatAndOmitsReplyToWhenNil() async throws {
        let (api, transport) = try await makeAPI()
        transport.answerRequests { _ in 1_695_600_000_654_321 }
        let timestamp = try await api.messageSend("ann@example.org", chat: "reed@example.org", body: "hello")
        XCTAssertEqual(timestamp, 1_695_600_000_654_321, "a request since libtacky 1.0.0-beta4: the stored row's stamp")

        let frame = try XCTUnwrap(transport.last("message", "send"))
        XCTAssertNotNil(frame.token)
        XCTAssertEqual(frame.args, ["acc": "ann@example.org", "chat": "reed@example.org", "body": "hello"])
        XCTAssertNil(frame.args.objectValue["reply_to_id"])
        XCTAssertNil(frame.args.objectValue["jid"])

        try await api.messageSend("ann@example.org", chat: "reed@example.org", body: "again", replyToID: "r1")
        let reply = try XCTUnwrap(transport.last("message", "send"))
        // libtacky 1.3 names the answered row by its id alone: `reply_to_ts` is refused.
        XCTAssertEqual(reply.args["reply_to_id"], "r1")
        XCTAssertNil(reply.args.objectValue["reply_to_ts"])
    }

    func testMessageSendFileSendsTheDashedThumbKeys() async throws {
        let (api, transport) = try await makeAPI()
        try await api.messageSendFile(
            "ann@example.org",
            chat: "reed@example.org",
            url: "https://files.example.org/a.png",
            name: "a.png",
            size: 1234,
            mime: "image/png",
            thumb: "data:image/png;base64,AQID",
            thumbWidth: 120,
            thumbHeight: 80
        )
        let frame = try XCTUnwrap(transport.last("message", "send_file"))
        XCTAssertNil(frame.token)
        XCTAssertEqual(frame.args["acc"], "ann@example.org")
        XCTAssertEqual(frame.args["chat"], "reed@example.org")
        XCTAssertEqual(frame.args["thumb-width"], 120)
        XCTAssertEqual(frame.args["thumb-height"], 80)
        XCTAssertEqual(frame.args["size"], 1234)
        XCTAssertEqual(frame.args["thumb"], "data:image/png;base64,AQID")
        XCTAssertNil(frame.args.objectValue["thumb_width"])
        XCTAssertNil(frame.args.objectValue["kind"])
        XCTAssertNil(frame.args.objectValue["duration"])
        XCTAssertNil(frame.args.objectValue["reply_to_ts"])

        try await api.messageSendFile("ann@example.org", chat: "reed@example.org", url: "https://x/v.ogg", kind: "voice", durationMilliseconds: 1500)
        let voice = try XCTUnwrap(transport.last("message", "send_file"))
        XCTAssertEqual(voice.args["kind"], "voice")
        XCTAssertEqual(voice.args["duration"], 1500)
        XCTAssertEqual(voice.args["size"], "")
        XCTAssertEqual(voice.args["thumb-width"], 0)
    }

    func testAFileAndAnAlbumGoAsAReply() async throws {
        let (api, transport) = try await makeAPI()
        try await api.messageSendFile("ann@example.org", chat: "reed@example.org", url: "https://x/a.pdf", caption: "this one", replyToID: "r-file")
        let file = try XCTUnwrap(transport.last("message", "send_file"))
        XCTAssertEqual(file.args["reply_to_id"], "r-file")
        XCTAssertEqual(file.args["caption"], "this one")

        await api.messageSendAlbum("ann@example.org", chat: "reed@example.org", files: [], caption: "these", replyToID: "r-album")
        let album = try XCTUnwrap(transport.last("message", "send_album"))
        XCTAssertEqual(album.args["reply_to_id"], "r-album")
        XCTAssertEqual(album.args["silent"], .null, "said only when asked")

        await api.messageSendAlbum("ann@example.org", chat: "reed@example.org", files: [], silent: true)
        XCTAssertEqual(transport.last("message", "send_album")?.args["silent"].boolValue, true)

        try await api.messageSendFile("ann@example.org", chat: "reed@example.org", url: "https://x/a.png", options: ChatSendOptions(silent: true, spoiler: "kompot"))
        let hidden = try XCTUnwrap(transport.last("message", "send_file"))
        XCTAssertEqual(hidden.args["silent"].boolValue, true)
        XCTAssertEqual(hidden.args["spoiler"].boolValue, true)
        XCTAssertEqual(hidden.args["spoiler_hint"], "kompot")
        XCTAssertEqual(file.args["spoiler"], .null)
    }

    /// a correction the backend refuses is an error, not a quiet nothing (2026-11-20: on the mac an edit went at the second try)
    func testARefusedEditIsThrown() async throws {
        let (api, transport) = try await makeAPI()
        transport.onSend = { [weak transport] frame in
            guard let token = frame.token, frame.module == "message", frame.method == "edit" else { return }
            transport?.fail(token, "The correction could not be encrypted: fetching keys for reed@example.org")
        }

        do {
            try await api.messageEdit("ann@example.org", chat: "reed@example.org", id: "r1", body: "fixed")
            XCTFail("the refusal was not thrown")
        } catch {
            XCTAssertTrue(ChatViewModel.waitsForKeys(error))
        }
        XCTAssertFalse(ChatViewModel.waitsForKeys(TackyError.backend("TACKY_MESSAGE EDIT NOT_OURS")))
    }

    /// a yes to an unencrypted call given in the call is for that call alone (master 1c333a4c)
    func testAYesGivenInACallIsForThatCallAlone() async throws {
        let (api, transport) = try await makeAPI()
        transport.answerRequests { _ in "" }
        try await api.groupcallAllowClear("ann@example.org", room: "team@conference.example.org")
        let frame = try XCTUnwrap(transport.last("groupcall", "join"))
        XCTAssertEqual(frame.args["allow_clear"], 1)
        XCTAssertEqual(frame.args["in_call"], 1)
        XCTAssertEqual(frame.args["jid"], "team@conference.example.org")
    }

    func testMessageHistoryLeavesTheWindowBoundsOutWhenNil() async throws {
        let (api, transport) = try await makeAPI()
        transport.answerRequests { _ in [] }
        _ = try await api.messageHistory("ann@example.org", chat: "reed@example.org", tag: "reed@example.org/back")
        let frame = try XCTUnwrap(transport.last("message", "history"))
        XCTAssertEqual(frame.args, ["acc": "ann@example.org", "chat": "reed@example.org", "limit": 50, "tag": "reed@example.org/back"])

        _ = try await api.messageHistory("ann@example.org", chat: "reed@example.org", limit: 20, tag: "t", before: 10)
        XCTAssertEqual(transport.last("message", "history")?.args["before"], 10)
        XCTAssertNil(transport.last("message", "history")?.args.objectValue["after"])
    }

    func testMessageReactIsARequestAndThrowsTheRefusal() async throws {
        let (api, transport) = try await makeAPI()
        transport.answerRequests { _ in "" }
        try await api.messageReact("ann@example.org", chat: "reed@example.org", id: "r1", emoji: "👍")
        let frame = try XCTUnwrap(transport.last("message", "react"))
        XCTAssertNotNil(frame.token)
        XCTAssertEqual(
            frame.args,
            ["acc": "ann@example.org", "chat": "reed@example.org", "id": "r1", "emoji": "👍"]
        )

        // Text, or two emoji, is refused by the backend and nothing is sent.
        transport.onSend = { [weak transport] frame in
            guard let token = frame.token else { return }
            transport?.fail(token, "a reaction is one emoji")
        }
        do {
            try await api.messageReact("ann@example.org", chat: "reed@example.org", id: "r1", emoji: "+1")
            XCTFail("the refusal should have thrown")
        } catch {
            XCTAssertEqual(error as? TackyError, .backend("a reaction is one emoji"))
        }
    }

    // MARK: - Mute and drafts (NOTIFY.md §2-§3)

    func testChatMuteSendsUntilAsSecondsOrNever() async throws {
        let (api, transport) = try await makeAPI()
        await api.chatMute("ann@example.org", jid: "reed@example.org", untilSeconds: 3600)
        let hour = try XCTUnwrap(transport.last("chats", "mute"))
        XCTAssertNil(hour.token)
        XCTAssertEqual(hour.args, ["acc": "ann@example.org", "jid": "reed@example.org", "until": 3600])
        XCTAssertEqual(hour.args["until"], .number(3600))

        await api.chatMute("ann@example.org", jid: "reed@example.org", untilSeconds: nil)
        let forever = try XCTUnwrap(transport.last("chats", "mute"))
        XCTAssertEqual(forever.args["until"], .string("never"))

        transport.answerRequests { _ in ["muted": false, "mentions": true, "source": "own"] }
        let level = try await api.chatUnmute("ann@example.org", jid: "reed@example.org")
        XCTAssertEqual(level.muted, false)
        XCTAssertEqual(transport.last("chats", "unmute")?.args, ["acc": "ann@example.org", "jid": "reed@example.org"])
    }

    func testChatDraftIsKeptInTheSyncStore() async throws {
        let (api, transport) = try await makeAPI()
        let store = FakeSyncStore()
        transport.answerRequests(store: store)
        await api.chatDraft("ann@example.org", jid: "reed@example.org", text: "half a thought")
        let frame = try XCTUnwrap(transport.last("sync", "set"))
        XCTAssertEqual(frame.args, ["acc": "ann@example.org", "ns": "shared", "key": "draft/reed@example.org", "value": #"{"text":"half a thought"}"#])
        XCTAssertEqual(api.storedDraft("ann@example.org", chat: "reed@example.org")?.text, "half a thought")

        // An emptied field deletes the key.
        await api.chatDraft("ann@example.org", jid: "reed@example.org", text: "")
        XCTAssertEqual(transport.last("sync", "delete")?.args, ["acc": "ann@example.org", "ns": "shared", "key": "draft/reed@example.org"])
        XCTAssertNil(store.value("draft/reed@example.org"))
    }

    func testASecretChatsDraftNeverGoesToTheStore() async throws {
        let (api, transport) = try await makeAPI()
        transport.answerRequests(store: FakeSyncStore())
        await api.chatDraft("ann@example.org", jid: "reed+e2e-1@telegram.example", text: "between us")
        // An OTR chat, known by its row (`kind` secret).
        _ = api.withStoredDraft("ann@example.org", ChatEntry(["jid": "reed@example.org/phone", "kind": "secret"]))
        await api.chatDraft("ann@example.org", jid: "reed@example.org/phone", text: "between us")
        XCTAssertTrue(transport.calls("sync", "set").isEmpty)
    }

    func testASendDeletesTheChatsDraft() async throws {
        let (api, transport) = try await makeAPI()
        transport.answerRequests(store: FakeSyncStore(["draft/reed@example.org": #"{"text":"hi"}"#])) { frame in
            frame.method == "send" ? 1_700_000_000_000_000 : nil
        }
        await api.syncLoad("ann@example.org")
        _ = try await api.messageSend("ann@example.org", chat: "reed@example.org", body: "hi")
        XCTAssertEqual(transport.last("sync", "delete")?.args["key"], "draft/reed@example.org")
    }

    func testChatDraftsReadsTextAndStampFromTheStore() async throws {
        let (api, transport) = try await makeAPI()
        transport.answerRequests(store: FakeSyncStore(["draft/reed@example.org": #"{"text":"hi"}"#, "pins/reed@example.org": "[]"]))
        let drafts = try await api.chatDrafts("ann@example.org")
        XCTAssertEqual(Array(drafts.keys), ["reed@example.org"])
        XCTAssertEqual(drafts["reed@example.org"]?.text, "hi")
        XCTAssertEqual(drafts["reed@example.org"]?.stamp.isEmpty, false)
        XCTAssertEqual(transport.last("sync", "list")?.args["ns"], "shared")
    }
}

// MARK: - Storage

extension TackyAPITests {
    func testStorageUnlockWithPinSendsTheDeviceKeyAsBase64() async throws {
        let (api, transport) = try await makeAPI()
        transport.answerRequests { _ in .null }
        try await api.storageUnlock(pin: "1234", deviceKey: Data([1, 2, 3]))
        let frame = try XCTUnwrap(transport.last("storage", "unlock"))
        XCTAssertNotNil(frame.token)
        XCTAssertEqual(frame.args, ["pin": "1234", "deviceKey": "AQID"])

        try await api.storageUnlock(pin: "1234", deviceKey: nil)
        XCTAssertEqual(transport.last("storage", "unlock")?.args, ["pin": "1234"])

        let key = Data((0 ..< 32).map { UInt8($0) })
        try await api.storageUnlock(deviceKey: key)
        XCTAssertEqual(transport.last("storage", "unlock")?.args, ["key": .string(key.base64EncodedString())])
        XCTAssertEqual(transport.last("storage", "unlock")?.args["key"].base64Data, key)
    }

    // The two tiers (libtacky 1.0.4): K2 rides beside K1 under its own
    // names, and a key left out is a key not sent.
    func testStorageUnlockCarriesTheMainTiersKeysBesideTheCallTiers() async throws {
        let (api, transport) = try await makeAPI()
        transport.answerRequests { _ in .null }
        let callKey = Data(repeating: 1, count: 32)
        let mainKey = Data(repeating: 2, count: 32)
        try await api.storageUnlock(pin: "135790", deviceKey: callKey, mainDeviceKey: mainKey, mainKey: mainKey)
        XCTAssertEqual(transport.last("storage", "unlock")?.args, [
            "pin": "135790",
            "deviceKey": .string(callKey.base64EncodedString()),
            "mainDeviceKey": .string(mainKey.base64EncodedString()),
            "mainKey": .string(mainKey.base64EncodedString())
        ])

        try await api.storageUnlock(deviceKey: callKey, mainKey: mainKey)
        XCTAssertEqual(transport.last("storage", "unlock")?.args, [
            "key": .string(callKey.base64EncodedString()),
            "mainKey": .string(mainKey.base64EncodedString())
        ])

        try await api.storageUnlock(deviceKey: nil, mainKey: mainKey)
        XCTAssertEqual(transport.last("storage", "unlock")?.args, ["mainKey": .string(mainKey.base64EncodedString())])
    }

    func testStorageSplitSetPassphraseAndTheSlotsOfBothTiers() async throws {
        let (api, transport) = try await makeAPI()
        transport.answerRequests { _ in "" }
        let callKey = Data(repeating: 1, count: 32)
        let mainKey = Data(repeating: 2, count: 32)
        let callB64 = JSONValue.string(callKey.base64EncodedString())
        let mainB64 = JSONValue.string(mainKey.base64EncodedString())

        try await api.storageSplit(pin: "135790", deviceKey: callKey, mainKey: mainKey, mainDeviceKey: mainKey)
        let split = try XCTUnwrap(transport.last("storage", "split"))
        XCTAssertNotNil(split.token)
        XCTAssertEqual(split.args, ["pin": "135790", "deviceKey": callB64, "mainKey": mainB64, "mainDeviceKey": mainB64])

        try await api.storageSplit(mainKey: mainKey)
        XCTAssertEqual(transport.last("storage", "split")?.args, ["mainKey": mainB64])

        try await api.storageSetPassphrase("correct horse")
        XCTAssertEqual(transport.last("storage", "set_passphrase")?.args, ["passphrase": "correct horse"])

        try await api.storageSetPin("135790", deviceKey: callKey, mainDeviceKey: mainKey)
        XCTAssertEqual(transport.last("storage", "set_pin")?.args, ["pin": "135790", "deviceKey": callB64, "mainDeviceKey": mainB64])
        try await api.storageSetPin("135790", deviceKey: callKey)
        XCTAssertEqual(transport.last("storage", "set_pin")?.args, ["pin": "135790", "deviceKey": callB64])

        try await api.storageSetDeviceKey(callKey, mainKey: mainKey)
        XCTAssertEqual(transport.last("storage", "set_device_key")?.args, ["key": callB64, "mainKey": mainB64])
        try await api.storageSetDeviceKey(callKey)
        XCTAssertEqual(transport.last("storage", "set_device_key")?.args, ["key": callB64])
    }

    func testStorageStatusCallIsReadableButNotOpen() async throws {
        let (api, transport) = try await makeAPI()
        transport.answerRequests { _ in "call" }
        let status = try await api.storageStatus()
        XCTAssertEqual(status, .call)
        XCTAssertFalse(status.isOpen, "the per-account stores are closed")
        XCTAssertTrue(status.isReadable, "accounts.db is open")
        XCTAssertTrue(StorageStatus.unlocked.isReadable)
        XCTAssertFalse(StorageStatus.locked.isReadable)
    }

    func testStorageInfoReadsBothKeyringsAndAnOlderBackendReadsAsOneTier() async throws {
        let (api, transport) = try await makeAPI()
        transport.answerRequests { _ in
            [
                "slots": ["pin", "device"], "hardware": ["pin"], "autolock": 60,
                "split": true, "tier": "call", "mainSlots": ["device"], "mainHardware": ["device"]
            ]
        }
        let info = try await api.storageLockInfo()
        XCTAssertTrue(info.split)
        XCTAssertEqual(info.tier, "call")
        XCTAssertEqual(info.mainSlots, ["device"])
        XCTAssertEqual(info.mainHardware, ["device"])
        XCTAssertTrue(info.deviceSlotOpensEverything)

        transport.answerRequests { _ in ["slots": ["pin", "device"], "hardware": ["pin"]] }
        let old = try await api.storageLockInfo()
        XCTAssertFalse(old.split)
        XCTAssertEqual(old.tier, "")
        XCTAssertEqual(old.mainSlots, ["pin", "device"], "one keyring: the same slots")
        XCTAssertEqual(old.mainHardware, ["pin"])
        XCTAssertTrue(old.deviceSlotOpensEverything)

        transport.answerRequests { _ in ["slots": ["pin", "device"], "split": true, "mainSlots": ["pin"]] }
        let mainWithoutDevice = try await api.storageLockInfo()
        XCTAssertFalse(mainWithoutDevice.deviceSlotOpensEverything, "K1 alone opens only the call tier")
    }

    func testStorageUnlockThrowsTheBackendsWords() async throws {
        let (api, transport) = try await makeAPI()
        transport.onSend = { [weak transport] frame in
            guard let token = frame.token else { return }
            transport?.fail(token, "wrong pin")
        }
        do {
            try await api.storageUnlock(pin: "0000", deviceKey: nil)
            XCTFail("the unlock should have thrown")
        } catch {
            XCTAssertEqual(error as? TackyError, .backend("wrong pin"))
        }
    }

    func testStorageStatusReadsTheBareString() async throws {
        let (api, transport) = try await makeAPI()
        transport.answerRequests { _ in "locked" }
        let status = try await api.storageStatus()
        XCTAssertEqual(status, .locked)
        XCTAssertFalse(status.isOpen)
        XCTAssertEqual(transport.last("storage", "status")?.args, [:])
    }

    // Review 2026-09-29, M3: the way out of a store no PIN opens.
    func testStorageDestroyIsARequestWithNoArguments() async throws {
        let (api, transport) = try await makeAPI()
        transport.answerRequests { _ in "" }
        try await api.storageDestroy()
        let sent = try XCTUnwrap(transport.last("storage", "destroy"))
        XCTAssertNotNil(sent.token)
        XCTAssertEqual(sent.args, [:])
    }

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
            ["acc": "ann@example.org", "serviceJid": "push.another.im", "node": "a1b2",
                "options": ["apushEncryptionPublicKey": "KEY=", "pushModule": .string(AppPushConfiguration.pushModule),
                "apushRead": "1"]]
                )
        XCTAssertTrue(apns.args["options"]["apushCalls"].isNull, "the APNs token takes messages only")

        let pushKit = try XCTUnwrap(frames.last)
        XCTAssertNil(pushKit.token)
        XCTAssertEqual(
            pushKit.args,
            ["acc": "ann@example.org", "serviceJid": "push.another.im", "node": "c3d4",
                "options": ["apushEncryptionPublicKey": "KEY=", "pushModule": .string(AppPushConfiguration.voipPushModule),
                "apushCalls": "only"]]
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
