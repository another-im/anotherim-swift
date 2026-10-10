import Foundation
import UserNotifications
import XCTest
@testable import AnotherIM

/// Where an account's push targets go (its own apushd, found per account),
/// what each platform registers (iOS: APNs + PushKit; the Mac: APNs alone,
/// calls included), what is withdrawn when the tokens or the service change,
/// and the call notice the extension shows on the Mac.
final class PushRegistrationTests: XCTestCase {
    private let ann = try! BareJID("ann@example.org") // swiftlint:disable:this force_try

    private func service(_ jid: String, features: [String] = [], category: String = "", type: String = "", identities: [JSONValue] = []) -> TackyService {
        TackyService([
            "jid": .string(jid),
            "name": "",
            "category": .string(category),
            "type": .string(type),
            "features": .array(features.map(JSONValue.string)),
            "identities": .array(identities)
        ])
    }

    // MARK: - The service

    func testTheServiceSayingPushIsChosenOverTheOtherServices() {
        let services = [
            service("upload.example.org", features: ["urn:xmpp:http:upload:0"]),
            service("apushd.example.org", features: ["http://jabber.org/protocol/disco#info", "urn:xmpp:push:0"])
        ]
        XCTAssertEqual(AppPushConfiguration.serviceJID(in: services, account: ann), "apushd.example.org")
    }

    func testOfSeveralPushServicesTheOneAtPushDotDomainWins() {
        let services = [
            service("other-push.example.org", features: ["urn:xmpp:push:0"]),
            service("PUSH.example.org", features: ["urn:xmpp:push:0"])
        ]
        XCTAssertEqual(AppPushConfiguration.serviceJID(in: services, account: ann), "push.example.org")
    }

    func testAPubsubPushIdentityIsEnoughWithoutTheFeature() {
        let byRow = service("notify.example.org", category: "pubsub", type: "push")
        let byIdentity = service("notify2.example.org", identities: [["category": "pubsub", "type": "push", "name": "apushd"]])
        XCTAssertEqual(AppPushConfiguration.serviceJID(in: [byRow], account: ann), "notify.example.org")
        XCTAssertEqual(AppPushConfiguration.serviceJID(in: [byIdentity], account: ann), "notify2.example.org")
        XCTAssertNil(AppPushConfiguration.foundServiceJID(in: [service("pubsub.example.org", category: "pubsub", type: "service")], account: ann))
    }

    func testWithNoPushServiceListedTheAccountsOwnPushDomainIsUsedNeverAnotherServers() {
        XCTAssertEqual(AppPushConfiguration.serviceJID(in: [], account: ann), "push.example.org")
        let carol = try! BareJID("carol@Other.NET") // swiftlint:disable:this force_try
        XCTAssertEqual(AppPushConfiguration.serviceJID(in: [], account: carol), "push.other.net")
    }

    func testAWalkNotFinishedKeepsTheServiceDeclaredBefore() {
        let before = AppPushRegistrar.Record(service: "apushd.example.org", nodes: ["aa"])
        XCTAssertEqual(AppPushRegistrar.chooseService(found: nil, previous: before, account: ann), "apushd.example.org")
        XCTAssertEqual(AppPushRegistrar.chooseService(found: "push.example.org", previous: before, account: ann), "push.example.org")
        XCTAssertEqual(AppPushRegistrar.chooseService(found: nil, previous: nil, account: ann), "push.example.org")
    }

    // MARK: - Per platform

    func testIOSRegistersTheAPNsTokenForMessagesAndThePushKitTokenForCallsOnly() {
        let regs = AppPushConfiguration.registrations(apnsToken: "aa", voIPToken: "bb", encryptionPublicKey: "KEY=", platform: .iOS)
        XCTAssertEqual(regs.count, 2)
        XCTAssertEqual(regs[0].node, "aa")
        XCTAssertFalse(regs[0].isVoIP)
        XCTAssertEqual(regs[0].options, ["apushEncryptionPublicKey": "KEY=", "pushModule": AppPushConfiguration.pushModule])
        XCTAssertEqual(regs[1].node, "bb")
        XCTAssertTrue(regs[1].isVoIP)
        XCTAssertEqual(
            regs[1].options,
            ["apushEncryptionPublicKey": "KEY=", "pushModule": AppPushConfiguration.voipPushModule, "apushCalls": "only"]
        )
    }

    func testTheMacRegistersTheAPNsTokenAloneForMessagesAndCalls() {
        let regs = AppPushConfiguration.registrations(apnsToken: "aa", voIPToken: "bb", encryptionPublicKey: "KEY=", platform: .macCatalyst)
        XCTAssertEqual(regs.count, 1, "no PushKit target on the Mac")
        XCTAssertEqual(regs[0].node, "aa")
        XCTAssertEqual(
            regs[0].options,
            ["apushEncryptionPublicKey": "KEY=", "pushModule": AppPushConfiguration.pushModule, "apushCalls": "also"]
        )
        XCTAssertTrue(["anotherimIOSdev", "anotherimIOSprod"].contains(regs[0].module), "the alert module: topic the bundle id")
        XCTAssertFalse(AppPushConfiguration.Platform.macCatalyst.usesVoIPPush)
        XCTAssertTrue(AppPushConfiguration.Platform.iOS.usesVoIPPush)
    }

    @MainActor
    func testTheMacRegistrarKeepsNoPushKitToken() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "PushRegistrationTests.\(UUID().uuidString)"))
        let mac = AppPushRegistrar(platform: .macCatalyst, defaults: defaults, logger: AppLogger())
        XCTAssertFalse(mac.setVoIPToken("bb"))
        XCTAssertNil(mac.voIPToken)
        let phone = AppPushRegistrar(platform: .iOS, defaults: defaults, logger: AppLogger())
        XCTAssertTrue(phone.setVoIPToken("bb"))
        XCTAssertFalse(phone.setVoIPToken("bb"), "the same token is no change")
    }

    // MARK: - What is withdrawn

    private func regs(_ nodes: [String]) -> [AppPushConfiguration.Registration] {
        nodes.map { AppPushConfiguration.Registration(node: $0, isVoIP: false, options: [:]) }
    }

    func testAServiceThatMovedTakesEveryOldTargetAlong() {
        let before = AppPushRegistrar.Record(service: "push.another.im", nodes: ["aa", "bb"])
        let stale = AppPushRegistrar.staleTargets(previous: before, service: "push.example.org", registrations: regs(["aa", "bb"]))
        XCTAssertEqual(Set(stale), [.init(service: "push.another.im", node: "aa"), .init(service: "push.another.im", node: "bb")])
    }

    func testANewTokenWithdrawsTheOldOneOnly() {
        let before = AppPushRegistrar.Record(service: "push.example.org", nodes: ["aa", "bb"])
        let stale = AppPushRegistrar.staleTargets(previous: before, service: "push.example.org", registrations: regs(["cc", "bb"]))
        XCTAssertEqual(stale, [.init(service: "push.example.org", node: "aa")])
    }

    func testAPushKitTargetLeftFromBeforeGoesOnTheMac() {
        let before = AppPushRegistrar.Record(service: "push.example.org", nodes: ["aa", "voip"])
        let mac = AppPushConfiguration.registrations(apnsToken: "aa", voIPToken: "voip", encryptionPublicKey: "K", platform: .macCatalyst)
        XCTAssertEqual(AppPushRegistrar.staleTargets(previous: before, service: "push.example.org", registrations: mac), [.init(service: "push.example.org", node: "voip")])
    }

    func testAnInstallFromBeforeTheLookupWithdrawsItsTargetsAtTheOldAddress() {
        let stale = AppPushRegistrar.staleTargets(previous: nil, service: "push.example.org", registrations: regs(["aa"]))
        XCTAssertEqual(stale, [.init(service: AppPushConfiguration.legacyServiceJID, node: "aa")])
        XCTAssertTrue(AppPushRegistrar.staleTargets(previous: nil, service: "push.another.im", registrations: regs(["aa"])).isEmpty)
    }

    func testNothingIsWithdrawnWhenNothingChanged() {
        let before = AppPushRegistrar.Record(service: "push.example.org", nodes: ["aa", "bb"])
        XCTAssertTrue(AppPushRegistrar.staleTargets(previous: before, service: "push.example.org", registrations: regs(["aa", "bb"])).isEmpty)
    }

    // MARK: - The call notice (the Mac)

    func testACallNoticeNamesTheCallerAndItsMedia() {
        let audio = AppPushNotice.callContent(for: AppCallPush(sender: "Bob@Example.org/phone", sessionID: "sid-1", media: [.audio], name: "Bob", account: "Ann@Example.org"))
        XCTAssertEqual(audio.title, "Incoming call from Bob")
        XCTAssertEqual(audio.body, "Incoming call")
        XCTAssertEqual(audio.threadIdentifier, "ann@example.org|bob@example.org")
        XCTAssertEqual(audio.categoryIdentifier, AppPushNotice.Category.call)
        XCTAssertEqual(audio.userInfo, ["account": "ann@example.org", "chat": "bob@example.org", "sid": "sid-1", "media": "audio", "name": "Bob"])

        let video = AppPushNotice.callContent(for: AppCallPush(sender: "bob@example.org", sessionID: "sid-2", media: [.audio, .video], name: nil, account: "ann@example.org"))
        XCTAssertEqual(video.title, "Incoming video call from bob", "no roster name: the address's local part")
        XCTAssertEqual(video.body, "Incoming video call")
        XCTAssertEqual(video.categoryIdentifier, AppPushNotice.Category.videoCall)
        XCTAssertEqual(video.userInfo["media"], "audio,video")
    }

    func testACallNoticesUserInfoReadsBackAsTheCall() {
        let push = AppCallPush(sender: "bob@example.org", sessionID: "sid-1", media: [.audio, .video], name: "Bob", account: "ann@example.org")
        let info: [AnyHashable: Any] = [AppPushNotice.Key.call: AppPushNotice.callContent(for: push).userInfo]
        XCTAssertEqual(AppPushNotice.call(fromUserInfo: info), push)
        XCTAssertNil(AppPushNotice.call(fromUserInfo: ["aps": ["alert": "x"]]))
    }

    func testTheCallNoticesActions() {
        XCTAssertEqual(AppPushNotice.callResponse(actionIdentifier: AppPushNotice.Action.answer), .answer(video: false))
        XCTAssertEqual(AppPushNotice.callResponse(actionIdentifier: AppPushNotice.Action.answerVideo), .answer(video: true))
        XCTAssertEqual(AppPushNotice.callResponse(actionIdentifier: AppPushNotice.Action.decline), .decline)
        XCTAssertEqual(AppPushNotice.callResponse(actionIdentifier: UNNotificationDefaultActionIdentifier), .open)
        XCTAssertNil(AppPushNotice.callResponse(actionIdentifier: UNNotificationDismissActionIdentifier), "a dismissed notice declines nothing")

        let categories = Dictionary(uniqueKeysWithValues: AppPushNotice.categories().map { ($0.identifier, $0) })
        let audio = try? XCTUnwrap(categories[AppPushNotice.Category.call])
        XCTAssertEqual(audio?.actions.map(\.identifier), [AppPushNotice.Action.answer, AppPushNotice.Action.decline])
        XCTAssertEqual(audio?.actions.first?.options.contains(.foreground), true, "Answer brings the app up")
        XCTAssertEqual(audio?.actions.last?.options.contains(.foreground), false, "Decline is handled in the background")
        XCTAssertEqual(
            categories[AppPushNotice.Category.videoCall]?.actions.map(\.identifier),
            [AppPushNotice.Action.answerVideo, AppPushNotice.Action.answer, AppPushNotice.Action.decline]
        )
    }

    func testANoticesThreadNamesTheChatATapOpens() {
        XCTAssertEqual(AppPushNotice.threadIdentifier(account: "Ann@Example.org", chat: "room@muc.example.org/carol"), "ann@example.org|room@muc.example.org")
        let chat = AppPushNotice.chat(fromThread: "ann@example.org|bob@example.org")
        XCTAssertEqual(chat?.account, "ann@example.org")
        XCTAssertEqual(chat?.chat, "bob@example.org")
        XCTAssertNil(AppPushNotice.chat(fromThread: ""))
        XCTAssertNil(AppPushNotice.chat(fromThread: "not-a-thread"))
    }

    func testOnlyTheMacsScreenOffersAnswerWithVideo() {
        XCTAssertTrue(CallAnswerOptions.offersAnswerWithVideo(offered: true, platform: .macCatalyst))
        XCTAssertFalse(CallAnswerOptions.offersAnswerWithVideo(offered: false, platform: .macCatalyst))
        XCTAssertFalse(CallAnswerOptions.offersAnswerWithVideo(offered: true, platform: .iOS))
        XCTAssertEqual(CallAnswerOptions.answerVideo(offered: true, withVideo: false, platform: .macCatalyst), false)
        XCTAssertNil(CallAnswerOptions.answerVideo(offered: true, withVideo: false, platform: .iOS), "iOS answers as offered")
    }
}
