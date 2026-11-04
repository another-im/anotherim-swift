import AnotherModels
import AnotherModelsFixtures
import Foundation
@testable import SecurityCore
import Testing

private func chat(_ jid: String) -> ChatID { ChatID(account: Fixtures.account, jid: jid) }

private let alice = chat("alice.smith@example.org")
private let room = chat("hiking.club@conference.example.org")

private func device(_ id: Int, _ trust: KeyDevice.Trust, active: Bool = true, fingerprint: String = "ab", newFingerprint: String = "") -> KeyDevice {
    KeyDevice(owner: alice.jid, device: id, fingerprint: fingerprint, active: active, trust: trust, newFingerprint: newFingerprint)
}

/// A client on fixtures whose chat reads as `security`.
@MainActor
private func client(_ security: ChatSecurity) -> SecurityClient {
    var client = SecurityClient.fixture()
    client.chat = { _ in security }
    return client
}

// A device as the wire describes it, and what may be decided about it.
struct KeyDeviceTests {
    @Test func aKeylessDeviceIsNotOfferedTrust() {
        let keyless = device(1, .undecided, fingerprint: "")
        #expect(!keyless.hasKey)
        #expect(keyless.choices == [.undecided, .untrusted])
        #expect(device(1, .undecided).choices == TrustChoice.allCases)
    }

    @Test func aPendingRefusalReadsAsDontTrust() {
        #expect(KeyDevice.Trust(wire: "undecided", pending: "untrusted") == .untrusted)
        #expect(KeyDevice.Trust(wire: "blind") == .trusted)
        #expect(KeyDevice.Trust(wire: "compromised").choice == nil)
        #expect(KeyDevice.Trust(wire: "something new") == .undecided)
    }

    @Test func setAllShowsWhatTheChangeableShare() {
        #expect([device(1, .trusted), device(2, .trusted), device(3, .compromised)].commonTrust == .trusted)
        #expect([device(1, .trusted), device(2, .untrusted)].commonTrust == nil)
        #expect(![device(1, .trusted), device(2, .compromised)].canSetAll)
        #expect([device(2, .untrusted, active: false), device(1, .trusted)].sortedForDisplay().map(\.device) == [1, 2])
    }

    @Test func certificateReasonsFromTheWire() {
        #expect(CertificateQuestion.Reason(wire: "self_signed") == .selfSigned)
        #expect(CertificateQuestion.Reason(wire: "hostname_mismatch") == .hostnameMismatch)
        #expect(CertificateQuestion.Reason(wire: "") == .other)
    }
}

// What the page says first, from the switch and the active devices.
@MainActor
struct ChatSecurityStatusTests {
    func status(_ security: ChatSecurity) async -> ChatSecurityModel.Status {
        let model = ChatSecurityModel(chat: alice, client: client(security))
        await model.reload()
        return model.status
    }

    @Test func theSwitchComesFirst() async {
        #expect(await status(ChatSecurity()) == .loading)
        #expect(await status(ChatSecurity(encrypted: false, devices: [device(1, .trusted)])) == .disabled)
    }

    @Test func onlyActiveDevicesCount() async {
        #expect(await status(ChatSecurity(encrypted: true)) == .noDevices)
        #expect(await status(ChatSecurity(encrypted: true, devices: [device(1, .undecided, active: false)])) == .noDevices)
        #expect(await status(ChatSecurity(encrypted: true, devices: [device(1, .trusted), device(2, .undecided, active: false)])) == .encrypted)
    }

    @Test func anUndecidedOrChangedKeyAsksForReview() async {
        #expect(await status(ChatSecurity(encrypted: true, devices: [device(1, .trusted), device(2, .undecided)])) == .review)
        #expect(await status(ChatSecurity(encrypted: true, devices: [device(1, .compromised)])) == .review)
        #expect(await status(ChatSecurity(encrypted: true, devices: [device(1, .trusted, newFingerprint: "cd")])) == .review)
        #expect(await status(ChatSecurity(encrypted: true, devices: [device(1, .trusted), device(2, .untrusted)])) == .encrypted)
        #expect(await status(ChatSecurity(encrypted: true, devices: [device(1, .untrusted, fingerprint: "")])) == .encrypted, "a refusal made before the key came")
    }

    @Test func aRoomAsksForItsMembers() async {
        #expect(await status(ChatSecurity(encrypted: true, room: RoomEncryption(attention: ["bob@example.org"]))) == .review)
        #expect(await status(ChatSecurity(encrypted: true, room: RoomEncryption())) == .encrypted)
    }
}

@MainActor
struct ChatSecurityModelTests {
    func model(_ chat: ChatID) async -> ChatSecurityModel {
        let model = ChatSecurityModel(chat: chat, client: .fixture())
        await model.reload()
        return model
    }

    @Test func trustComesBackOnTheList() async throws {
        let model = await model(alice)
        #expect(model.status == .review)
        #expect(model.devices.count == 4)
        #expect(model.inactive.count == 1)
        let laptop = try #require(model.devices.first { $0.label == "Laptop" })
        await model.setTrust(laptop, .trusted)
        await model.reload()
        #expect(model.devices.first { $0.label == "Laptop" }?.trust == .trusted)
    }

    @Test func setAllLeavesAKeylessDeviceOutOfTrust() async {
        let model = await model(alice)
        #expect(model.devices.canSetAll)
        await model.setAll(.trusted)
        await model.reload()
        #expect(model.devices.first { $0.label == "Tablet" }?.trust == .undecided)
        #expect(model.devices.filter(\.hasKey).allSatisfy { $0.trust == .trusted || $0.trust == .compromised })
        await model.setAll(.untrusted)
        await model.reload()
        #expect(model.devices.filter(\.isSettable).allSatisfy { $0.trust == .untrusted })
    }

    @Test func acceptingTheNewKeyEndsTheCompromise() async throws {
        let model = await model(alice)
        let changed = try #require(model.devices.first { $0.trust == .compromised })
        await model.acceptKey(changed)
        let now = try #require(model.devices.first { $0.device == changed.device })
        #expect(now.fingerprint == changed.newFingerprint)
        #expect(now.isSettable)
        #expect(now.newFingerprint.isEmpty)
    }

    @Test func aRefusalIsSaidOnce() async throws {
        let model = await model(chat("mallory@example.invalid"))
        let changed = try #require(model.devices.first { $0.trust == .compromised })
        await model.acceptKey(changed)
        #expect(model.error == "The device now claims another key than the one shown.")
    }

    @Test func aRoomsMembersWaitingComeFirst() async {
        let model = await model(room)
        #expect(model.status == .review)
        #expect(model.members.map(\.jid) == ["bob@example.org", "alice@example.org"])
        await model.setMode(.modern)
        #expect(model.security.room?.mode == .modern)
        let bob = model.members[0].devices[0]
        await model.setTrust(bob, .trusted)
        await model.reload()
        #expect(model.status == .encrypted)
    }

    @Test func theSwitch() async {
        let model = await model(alice)
        await model.setEncrypted(false)
        #expect(model.status == .disabled)
    }

    @Test func followingReadsAgainOnChange() async throws {
        let client = SecurityClient.fixture()
        let model = ChatSecurityModel(chat: alice, client: client)
        let following = Task { await model.follow() }
        defer { following.cancel() }
        while !model.isLoaded { await Task.yield() }
        try await client.setEncrypted(alice, false)
        while model.status != .disabled { await Task.yield() }
    }
}

// Keys compared by code, as Conversations and Dino write it.
@MainActor
struct VerificationTests {
    @Test func ourCodeReadsBack() throws {
        let uri = VerificationCode.uri(jid: "me@example.org", device: 42, fingerprint: "AB CD 01")
        #expect(uri == "xmpp:me@example.org?omemo-sid-42=abcd01")
        let parsed = try #require(VerificationCode.parse(uri))
        #expect(parsed.jid == "me@example.org")
        #expect(parsed.keys == [42: "abcd01"])
    }

    @Test func otherCodesAreNotKeys() throws {
        #expect(VerificationCode.parse("https://example.org") == nil)
        #expect(VerificationCode.parse("xmpp:me@example.org?join") == nil)
        #expect(VerificationCode.parse("xmpp:me@example.org?omemo-sid-x=ab") == nil)
        let two = try #require(VerificationCode.parse("xmpp:Me%40example.org/phone?omemo-sid-1=ab;omemo-sid-2=CD"))
        #expect(two.jid == "me@example.org")
        #expect(two.keys == [1: "ab", 2: "cd"])
    }

    @Test func aCodeTrustsTheKeysItNames() async throws {
        let model = ChatSecurityModel(chat: alice, client: .fixture())
        await model.reload()
        let laptop = try #require(model.devices.first { $0.label == "Laptop" })
        let code = VerificationCode.uri(jid: alice.jid, device: laptop.device, fingerprint: laptop.fingerprint)
        #expect(await model.verify(code: code) == .verified(1))
        await model.reload()
        #expect(model.devices.first { $0.label == "Laptop" }?.trust == .trusted)
        #expect(await model.verify(code: VerificationCode.uri(jid: "eve@example.org", device: 1, fingerprint: "ab")) == .someoneElse)
        #expect(await model.verify(code: VerificationCode.uri(jid: alice.jid, device: laptop.device, fingerprint: "00")) == .noMatch)
    }

    @Test func noCodeBeforeTheKey() {
        let model = ChatSecurityModel(chat: alice, client: client(ChatSecurity()))
        #expect(model.ownCode == nil)
    }
}

@MainActor
struct AccountSecurityTests {
    @Test func ownDevicesAndClearingThem() async throws {
        let model = AccountKeysModel(account: Fixtures.account, client: .fixture())
        await model.reload()
        #expect(model.devices.count == 2)
        #expect(model.inactiveCount == 1)
        #expect(model.ownCode?.hasPrefix("xmpp:\(Fixtures.account)?omemo-sid-1234567=") == true)
        await model.forgetInactive()
        #expect(model.inactiveCount == 0)
        await model.remove(try #require(model.devices.first))
        #expect(model.devices.count == 1)
        await model.rename("  Work phone ")
        #expect(model.keys.own.label == "Work phone")
        await model.setBlindTrust(true)
        #expect(model.keys.blindTrust)
    }

    @Test func certificatesOfTheAccountAndOfTheApp() async {
        let client = SecurityClient.fixture()
        let account = CertificatesModel(account: Fixtures.account, client: client)
        await account.reload()
        #expect(account.entries.map(\.host) == ["example.org", "upload.example.org"])
        await account.untrust("example.org")
        #expect(account.entries.map(\.host) == ["upload.example.org"])
        let app = CertificatesModel(account: nil, client: client)
        await app.reload()
        #expect(app.entries.first?.ignoreEnded == true)
    }

    @Test func anAnswerIsKeptAndTheQuestionCloses() async {
        let client = SecurityClient.fixture(question: Fixtures.certificateQuestion)
        var questions = client.questions().makeAsyncIterator()
        #expect(await questions.next() == Fixtures.certificateQuestion)
        let prompt = CertificatePromptModel(question: Fixtures.certificateQuestion, client: client)
        await prompt.answer(.ignoreErrors)
        #expect(prompt.isDone)
        #expect(await questions.next() == .some(nil))
        let accepted = CertificatesModel(account: Fixtures.account, client: client)
        await accepted.reload()
        #expect(accepted.entries.filter { $0.host == "example.org" }.count == 2)
    }

    @Test func aCaptchaWaitsForItsAnswerAndAWrongOneIsSaid() async {
        var client = SecurityClient.fixture()
        var sent: [String: [String]]?
        client.answerCaptcha = { _, answers in
            sent = answers
            if answers?["ocr"] == ["wrong"] { throw URLError(.badServerResponse) }
        }
        let prompt = CaptchaPromptModel(question: Fixtures.captchaQuestion, client: client)
        #expect(!prompt.canSend, "the picture's field is required")
        prompt.answers["ocr"] = ["wrong"]
        await prompt.send()
        #expect(prompt.error != nil)
        #expect(!prompt.isDone && !prompt.canSend, "spent")
        let again = CaptchaPromptModel(question: Fixtures.captchaQuestion, client: client)
        again.answers["ocr"] = ["x7k2"]
        await again.send()
        #expect(again.isDone)
        #expect(sent?["challenge"] == ["c1"], "hidden fields ride along")
    }
}

private struct Refusal: LocalizedError {
    var errorDescription: String? { "refused" }
}

/// What the client was asked, in order.
@MainActor
private final class Log {
    var calls: [String] = []
}

@MainActor
struct AccountKeysWritesTests {
    @Test func followingReadsAgainOnEveryChangeOfTheAccountsKeys() async throws {
        let client = SecurityClient.fixture()
        let model = AccountKeysModel(account: Fixtures.account, client: client)
        let following = Task { await model.follow() }
        defer { following.cancel() }
        while !model.isLoaded { await Task.yield() }
        await client.setBlindTrust(Fixtures.account, true)
        while !model.keys.blindTrust { await Task.yield() }
    }

    @Test func aTrustAlreadyGivenByOurWordIsNotGivenAgain() async throws {
        let log = Log()
        var client = SecurityClient.fixture()
        let fixture = client.setTrust
        client.setTrust = { owner, device, choice in
            log.calls.append("\(owner.jid) \(device) \(choice.rawValue)")
            await fixture(owner, device, choice)
        }
        let model = AccountKeysModel(account: Fixtures.account, client: client)
        await model.reload()
        let mac = try #require(model.devices.first { $0.label == "Mac" })
        let firefox = try #require(model.devices.first { $0.label == "Firefox" })
        await model.setTrust(mac, .trusted)
        #expect(log.calls.isEmpty, "trusted and verified already")
        await model.setTrust(firefox, .trusted)
        #expect(log.calls == ["\(Fixtures.account) 2345678 trusted"], "an own device is the account's own chat")
        await model.reload()
        #expect(model.devices.first { $0.label == "Firefox" }?.trust == .trusted)
    }

    @Test func setAllTurnsEveryDeviceThatCanBe() async {
        let model = AccountKeysModel(account: Fixtures.account, client: .fixture())
        await model.reload()
        await model.setAll(.untrusted)
        await model.reload()
        #expect(model.devices.allSatisfy { $0.trust == .untrusted })
    }

    @Test func aRefusedWriteIsSaidAndACancelledOneIsNot() async {
        var client = SecurityClient.fixture()
        client.removeDevice = { _, _ in throw Refusal() }
        client.forgetInactive = { _ in throw CancellationError() }
        let model = AccountKeysModel(account: Fixtures.account, client: client)
        await model.reload()
        await model.forgetInactive()
        #expect(model.error == nil)
        #expect(!model.isWorking)
        await model.remove(model.devices[0])
        #expect(model.error == "refused")
        #expect(model.devices.count == 2)
    }

    @Test func certificatesThatCannotBeReadOrUntrustedAreSaid() async {
        var client = SecurityClient.fixture()
        client.certificates = { _ in throw Refusal() }
        client.untrustCertificate = { _, _ in throw Refusal() }
        let model = CertificatesModel(account: Fixtures.account, client: client)
        await model.reload()
        #expect(model.error == "refused")
        #expect(model.isLoaded && model.entries.isEmpty)
        model.error = nil
        await model.untrust("example.org")
        #expect(model.error == "refused")
    }

    @Test func aRefusedAnswerLeavesTheQuestionOpen() async {
        var client = SecurityClient.fixture(question: Fixtures.certificateQuestion)
        client.answer = { _, _ in throw Refusal() }
        let prompt = CertificatePromptModel(question: Fixtures.certificateQuestion, client: client)
        await prompt.answer(.trust)
        #expect(prompt.error == "refused")
        #expect(!prompt.isDone && !prompt.isWorking)
    }
}

@MainActor
struct ChatSecurityWritesTests {
    @Test func aRoomsMemberIsKnownByTheirAddress() async {
        let model = ChatSecurityModel(chat: room, client: .fixture())
        await model.reload()
        #expect(model.members.map(\.id) == model.members.map(\.jid))
    }

    @Test func resettingTheSessionsGoesToTheClientAndARefusalIsSaid() async {
        let log = Log()
        var client = SecurityClient.fixture()
        client.resetSessions = { chat in
            log.calls.append(chat.jid)
            if chat == room { throw Refusal() }
        }
        let model = ChatSecurityModel(chat: alice, client: client)
        await model.resetSessions()
        #expect(model.error == nil)
        #expect(model.isLoaded, "read again after")
        let refused = ChatSecurityModel(chat: room, client: client)
        await refused.resetSessions()
        #expect(refused.error == "refused")
        #expect(log.calls == [alice.jid, room.jid])
    }

    @Test func aCancelledWriteSaysNothing() async {
        var client = SecurityClient.fixture()
        client.setMode = { _, _ in throw CancellationError() }
        let model = ChatSecurityModel(chat: room, client: client)
        await model.setMode(.modern)
        #expect(model.error == nil)
        #expect(!model.isLoaded, "nothing read again")
    }
}
