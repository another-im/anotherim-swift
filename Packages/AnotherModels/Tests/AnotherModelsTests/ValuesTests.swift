import AnotherModels
import AnotherModelsFixtures
import Foundation
import Testing

/// The small rules on the values the screens read.
struct ValueRulesTests {
    @Test func aMuteWithAStampItCannotReadIsForever() {
        #expect(Mute(muted: true, until: "next week") == .forever)
        #expect(Mute(muted: true, until: "never") == .forever)
        #expect(Mute(muted: false, until: "never") == nil)
    }

    @Test func aRoomRefusalNamesNotAllowed() {
        #expect(RoomRefusal("not-allowed") == .notAllowed)
        #expect(RoomRefusal(" strange ") == .other("strange"))
    }

    @Test func mediaKindsHaveTheirWireWords() {
        #expect(MediaKind.allCases.map(\.wire) == ["media", "file", "audio", "link"])
    }

    @Test func aMediaItemsAttachmentIsTheOneAtItsIndex() {
        var row = MessageItem(key: 1, sender: Fixtures.alice, kind: .media)
        row.attachments = [AnotherModels.Attachment(kind: .image, name: "a.jpg", mime: "image/jpeg", size: 1)]
        #expect(MediaItem(message: row, index: 0).attachment?.name == "a.jpg")
        #expect(MediaItem(message: row, index: 3).attachment == nil)
        #expect(MediaItem(message: row).attachment == nil)
    }

    @Test func titlesFallBack() {
        #expect(Place(latitude: 0, longitude: 0, address: "Main St").title == "Main St")
        #expect(Place(latitude: 0, longitude: 0, name: "Cafe", address: "Main St").title == "Cafe")
        #expect(ContactCard(jid: "", phones: ["+1 555"]).title == "+1 555")
        #expect(ContactCard(jid: "bob@x.org").title == "bob@x.org")
    }

    @Test func aServerChoiceIsAdvancedWithAnyOverride() {
        #expect(!ServerChoice().hasAdvanced)
        #expect(ServerChoice(port: 5223).hasAdvanced)
        #expect(ServerChoice(websocketURL: "wss://x").hasAdvanced)
    }

    @Test func aRingingCallIsIncomingAndNotOurs() {
        let peer = ChatID(account: Fixtures.account, jid: Fixtures.alice.jid)
        #expect(OngoingCall(id: "1", peer: peer, name: "Alice", outgoing: false, phase: .incoming).isRinging)
        #expect(!OngoingCall(id: "2", peer: peer, name: "Alice", outgoing: true, phase: .incoming).isRinging)
    }

    @Test func aGroupCallInvitationPreviewsAsACall() {
        let video = MessageItem(key: 1, sender: Fixtures.alice, kind: .invitation(room: "club@x", video: true))
        let audio = MessageItem(key: 2, sender: Fixtures.alice, kind: .invitation(room: "club@x", video: false))
        #expect(MessagePreview(video).symbol == "video")
        #expect(MessagePreview(audio).symbol == "phone")
    }

    @Test func roomEncryptionIsEligibleWithNothingInTheWay() {
        #expect(RoomEncryption().eligible)
    }

    @Test func listedThingsAreKnownByTheirAddress() {
        #expect(Gateway(jid: "telegram.x", name: "Telegram", network: "telegram", linked: false).id == "telegram.x")
        #expect(AbsentMember(jid: "carol@x").id == "carol@x")
        #expect(BotCommand(node: "help", name: "Help").id == "help")
        #expect(Contact(jid: "bob@x", name: "Bob").id == "bob@x")
        #expect(Occupant(nick: "bob").id == "bob")
        #expect(Account(jid: "me@x", name: "Me").id == "me@x")
        #expect(ListedRoom(jid: "club@muc.x").id == "club@muc.x")
        #expect(PersonHit(jid: "ann@x", name: "Ann").id == "ann@x")
        #expect(AccountContacts(account: "me@x", contacts: []).id == "me@x")
        #expect(AcceptedCertificate(host: "x.org").id == "x.org")
        #expect(GroupCall.Participant(nick: "ann", leg: .connected).id == "ann")
        #expect(LetterSection.sections(["Ann"]) { $0 }.map(\.id) == ["A"])
    }

    @Test func aKeyIsKnownByItsOwnerAndDevice() {
        #expect(KeyDevice(owner: "bob@x", device: 7).id == "bob@x#7")
    }

    @Test func aCertificateQuestionIsKnownByWhereItWasMetAndTheCertificate() {
        let question = CertificateQuestion(scope: .registration, account: "x.org", host: "xmpp.x.org", sha256: "AB:CD")
        #expect(question.id == "registration|x.org|xmpp.x.org|AB:CD")
    }

    @Test func aScheduledMessageIsKnownByItsKey() {
        #expect(ScheduledMessage(key: 42, preview: MessagePreview(text: "later"), date: Date()).id == 42)
    }

    @Test func plainValuesKeepWhatTheyAreGiven() {
        let run = StyledRun(text: "bold", styles: [.bold], marker: true)
        #expect(run.text == "bold" && run.styles == [.bold] && run.marker)
        let line = ConsoleLine(outgoing: true, date: Date(timeIntervalSince1970: 1), xml: "<presence/>")
        #expect(line.outgoing && line.xml == "<presence/>")
        #expect(line.id != ConsoleLine(outgoing: true, date: line.date, xml: line.xml).id, "every line is its own")
        let session = AccountSession(id: "s1", name: "Phone", connected: true)
        #expect(session.lastSeen == nil && session.address.isEmpty)
        let stage = CommandStage(session: "s", notes: ["n"])
        #expect(stage.form == nil && stage.actions.isEmpty && !stage.done)
        let notice = CallNotice(.notAnswered, "Busy")
        #expect(notice.kind == .notAnswered && notice.text == "Busy")
    }

    @Test func aServerTellsItsIdentitiesAndTheXEPsOfKnownFeatures() {
        var info = ServerInfo(domain: "x.org", identities: [ServerInfo.Identity(category: "server", type: "im", name: "Prosody")])
        info.connection = [ServerInfo.Fact("tls", "1.3")]
        #expect(info.identities.first?.name == "Prosody")
        #expect(info.connection.first?.value == "1.3")
        #expect(info.push == .unknown && info.features.isEmpty)
        #expect(ServerInfo.xep(for: "jabber:iq:register")?.number == "XEP-0077")
        #expect(ServerInfo.xep(for: "urn:nobody:knows") == nil)
    }

    @Test func aHitIsDatedByItsKey() {
        let hit = MessageHit(chat: ChatID(account: "a@b", jid: "c@d"), key: 1_000_000, isRoom: false, preview: MessagePreview(text: ""))
        #expect(hit.date == Date(timeIntervalSince1970: 1))
    }
}

/// What a client does where its maker gave nothing: the defaults.
@MainActor
struct ClientDefaultsTests {
    private let chat = ChatID(account: Fixtures.account, jid: Fixtures.alice.jid)

    @Test func theConversationsDefaults() async throws {
        let client = ConversationClient.fixture()
        let row = MessageItem(key: 1, sender: Fixtures.me)
        try await client.groupCall(chat, false)
        #expect(client.filesAllowed())
        #expect(!client.focusesOnOpen())
        try await client.vote(chat, "p", [0])
        try await client.closePoll(chat, "p")
        try await client.reportSpam(chat)
        try await client.sendVideoNote(chat, URL(fileURLWithPath: "/tmp/v.mp4"), 1)
        #expect(await client.stickerPacks(chat.account).isEmpty)
        #expect(try await client.stickerCatalogue(chat.account).isEmpty)
        try await client.importStickers(chat.account, "uri")
        try await client.removeStickers(chat.account, "pack")
        try await client.sendSticker(chat, "pack", "sticker")
        #expect(try await client.scheduledMessages(chat).isEmpty)
        try await client.sendScheduledNow(chat, 1)
        try await client.cancelScheduled(chat, 1)
        try await client.selectAction(chat, row, "a")
        #expect(!client.attachesLinkPreviews())
        let url = try #require(URL(string: "https://example.org"))
        #expect(try await client.previewLink(chat, url).url == url)
    }

    @Test func theChatListsDefaults() async throws {
        let client = ChatListClient.fixture()
        _ = await client.tags()
        var changes = client.tagChanges().makeAsyncIterator()
        #expect(await changes.next() == nil)
        try await client.saveTag(ChatTag(id: "", name: "x", filter: TagFilter()))
        try await client.removeTag("x")
    }

    @Test func theSettingsDefaults() async throws {
        let client = SettingsClient.fixture()
        #expect(await client.pinEnabled() == false)
        #expect(await client.clearPin() == nil)
        #expect(try await client.exportBackup("pass", true).path == "/dev/null")
    }

    @Test func theAccountsDefaults() async throws {
        let client = AccountsClient.fixture()
        #expect(try await client.linkDevice(Fixtures.account).isEmpty)
        #expect(await client.sessions(Fixtures.account).isEmpty)
        #expect(try await client.profile(Fixtures.account) == Profile())
        try await client.saveProfile(Fixtures.account, Profile())
        #expect(await client.gateways(Fixtures.account).isEmpty)
        #expect(try await client.gatewayStep(Fixtures.account, "gw").linked == false)
        #expect(try await client.linkGateway(Fixtures.account, "gw", [:]).linked)
        try await client.unlinkGateway(Fixtures.account, "gw")
        var console = client.console(Fixtures.account).makeAsyncIterator()
        #expect(await console.next() == nil)
    }

    @Test func theSecurityDefaults() async throws {
        let client = SecurityClient.fixture()
        var captchas = client.captchas().makeAsyncIterator()
        _ = await captchas.next()
    }

    // The defaults a fixture overrides: a client made with only what it must be given.

    @Test func theConversationsOwnDefaults() async throws {
        let base = ConversationClient.fixture()
        let client = ConversationClient(
            header: base.header, history: base.history, jump: base.jump, cancel: base.cancel, events: base.events, send: base.send,
            edit: base.edit, retract: base.retract, react: base.react, resend: base.resend, forward: base.forward, sendFiles: base.sendFiles,
            sendVoice: base.sendVoice, revisions: base.revisions, readers: base.readers, markRead: base.markRead, chatState: base.chatState,
            draft: base.draft, saveDraft: base.saveDraft, setEncrypted: base.setEncrypted, media: base.media, mediaChanges: base.mediaChanges,
            fetchMedia: base.fetchMedia, acceptInvitation: base.acceptInvitation, declineInvitation: base.declineInvitation, search: base.search,
            setPinned: base.setPinned, addContact: base.addContact, block: base.block
        )
        try await client.unblock(chat)
        try await client.rejoin(chat, nil, nil)
        try await client.groupCall(chat, true)
        await client.sendPlaintext(chat, MessageItem(key: 1, sender: Fixtures.me))
        #expect(client.filesAllowed())
    }

    @Test func theChatListsOwnDefaults() async throws {
        let base = ChatListClient.fixture()
        let client = ChatListClient(
            load: base.load, changes: base.changes, markRead: base.markRead, setPinned: base.setPinned, mute: base.mute,
            setNotify: base.setNotify, close: base.close, leave: base.leave, acceptInvitation: base.acceptInvitation,
            declineInvitation: base.declineInvitation, setBlocked: base.setBlocked
        )
        #expect(await client.roster().isEmpty)
        let page = try await client.searchMessages(Fixtures.account, "hi", nil)
        #expect(page.hits.isEmpty && page.next == nil)
        #expect(await client.requests().isEmpty)
        var ticks = client.requestChanges().makeAsyncIterator()
        #expect(await ticks.next() == nil)
    }

    @Test func theDetailsOwnDefaults() async throws {
        let base = ChatDetailsClient.fixture()
        let client = ChatDetailsClient(
            details: base.details, changes: base.changes, rename: base.rename, requestSubscription: base.requestSubscription,
            setSharing: base.setSharing, removeContact: base.removeContact, setBlocked: base.setBlocked, mute: base.mute,
            setNotify: base.setNotify, setEncrypted: base.setEncrypted, setSubject: base.setSubject, setNick: base.setNick,
            invite: base.invite, leave: base.leave, removeRoom: base.removeRoom, perform: base.perform, unban: base.unban,
            roomForm: base.roomForm, saveRoomForm: base.saveRoomForm, setRoomAvatar: base.setRoomAvatar, destroyRoom: base.destroyRoom
        )
        try await client.cancelRequest(chat)
        await client.refreshAvatar(chat)
        try await client.groupCall(chat, false)
        try await client.reportSpam(chat)
        try await client.setEphemeral(chat, 60)
        #expect(await client.commands(chat).isEmpty)
        #expect(try await client.runCommand(chat, "help", nil, nil, [:]).done, "with no service a command is over at once")
    }

    @Test func theCallsOwnDefaults() async {
        let base = CallsClient.fixture()
        let client = CallsClient(
            history: base.history, historyChanges: base.historyChanges, delete: base.delete, start: base.start,
            state: base.state, stateChanges: base.stateChanges, perform: base.perform
        )
        #expect(await client.contacts().isEmpty)
    }

    @Test func theSecuritysOwnDefaults() async throws {
        let base = SecurityClient.fixture()
        let client = SecurityClient(
            chat: base.chat, changes: base.changes, setEncrypted: base.setEncrypted, setMode: base.setMode, setTrust: base.setTrust,
            acceptKey: base.acceptKey, resetSessions: base.resetSessions, account: base.account, setBlindTrust: base.setBlindTrust,
            setDeviceLabel: base.setDeviceLabel, removeDevice: base.removeDevice, forgetInactive: base.forgetInactive,
            certificates: base.certificates, untrustCertificate: base.untrustCertificate, questions: base.questions, answer: base.answer
        )
        let question = CaptchaQuestion(id: "c", account: Fixtures.account, asker: "room@x", form: DataForm(title: "", fields: []))
        try await client.answerCaptcha(question, nil)
    }

    @Test func theComposesOwnDefaults() async throws {
        let base = ComposeClient.fixture()
        let client = ComposeClient(
            accounts: base.accounts, contacts: base.contacts, recipients: base.recipients, lookup: base.lookup, addContact: base.addContact,
            defaultNick: base.defaultNick, defaultService: base.defaultService, roomPreview: base.roomPreview,
            discoverRooms: base.discoverRooms, joinRoom: base.joinRoom, createGroup: base.createGroup, requests: base.requests,
            requestChanges: base.requestChanges, answer: base.answer
        )
        #expect(try await client.findPeople(Fixtures.account, "ann").isEmpty)
        let link = try await client.invite(Fixtures.account)
        #expect(XMPPLink(link)?.jid == Fixtures.account)
    }

    @Test func theContactsOwnDefaults() async throws {
        let base = ContactsClient.fixture()
        let client = ContactsClient(
            contacts: base.contacts, requests: base.requests, changes: base.changes, rename: base.rename,
            requestSubscription: base.requestSubscription, setSharing: base.setSharing, setBlocked: base.setBlocked,
            remove: base.remove, refreshAvatar: base.refreshAvatar
        )
        try await client.setGroups(chat, ["Work"])
    }
}
