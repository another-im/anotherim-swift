import AnotherModels
import AnotherModelsFixtures
import Foundation
@testable import SettingsCore
import Testing

/// What the screens wrote, and what the backend answers.
@MainActor
private final class Backend {
    var privacyWrites: [PrivacySettings] = []
    var attachmentWrites: [AttachmentSettings] = []
    var autolock: Int? = 300
    var autolockRefusal: String?
    var locks = 0

    var client: SettingsClient {
        let fixture = SettingsClient.fixture()
        var client = fixture
        client.setPrivacy = { self.privacyWrites.append($0) }
        client.setAttachments = { self.attachmentWrites.append($0) }
        client.autolock = { self.autolock }
        client.setAutolock = { seconds in
            if let refusal = self.autolockRefusal { return refusal }
            self.autolock = seconds
            return nil
        }
        client.lockNow = { self.locks += 1 }
        return client
    }
}

@MainActor
struct SettingsModelTests {
    private let backend = Backend()

    @Test func aSwitchGoesToTheClientOnce() async {
        let model = SettingsModel(client: backend.client)
        model.privacy.typingStatus = false
        await model.pending?.value
        #expect(backend.privacyWrites.map(\.typingStatus) == [false])

        model.privacy.typingStatus = false
        await model.pending?.value
        #expect(backend.privacyWrites.count == 1, "no change, no write")
    }

    @Test func limitsStayInTheirRange() async {
        let model = SettingsModel(client: backend.client)
        model.attachments.wifiLimitMegabytes = 500
        await model.pending?.value
        #expect(model.attachments.wifiLimitMegabytes == 100)
        #expect(backend.attachmentWrites.map(\.wifiLimitMegabytes) == [100])

        model.attachments.cellularLimitMegabytes = 0
        await model.pending?.value
        #expect(model.attachments.cellularLimitMegabytes == 1)
    }

    @Test func theAutolockIsReadAndADelayNotOfferedReadsAsOff() async {
        let model = SettingsModel(client: backend.client)
        #expect(model.autolock == nil)
        await model.load()
        #expect(model.autolock == 300)

        backend.autolock = 42
        await model.load()
        #expect(model.autolock == 0)
    }

    @Test func anAutolockTheBackendDidNotSayStaysUnknown() async {
        backend.autolock = nil
        let model = SettingsModel(client: backend.client)
        await model.load()
        #expect(model.autolock == nil, "not Never")

        backend.autolock = 300
        await model.load()
        backend.autolock = nil
        await model.load()
        #expect(model.autolock == 300, "what it said last")
    }

    @Test func aRefusedAutolockGoesBackAndSaysWhy() async {
        let model = SettingsModel(client: backend.client)
        await model.load()
        await model.setAutolock(60)
        #expect(model.autolock == 60)

        backend.autolockRefusal = "storage is not unlocked"
        await model.setAutolock(900)
        #expect(model.autolock == 60)
        #expect(model.error == "storage is not unlocked")
    }

    @Test func lockNowLocks() async {
        let model = SettingsModel(client: backend.client)
        await model.lockNow()
        #expect(backend.locks == 1)
    }
}
