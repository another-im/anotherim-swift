import Observation
import UIKit

/// what one app's card shows
@MainActor
@Observable
final class WebxdcCard {
    enum State: Equatable {
        case unread
        /// its file is not on this device
        case away
        case ready
        /// the message is no app: there is nothing to open
        case none
        case failed(String)
    }

    let place: WebxdcPlace
    fileprivate(set) var state: State = .unread
    fileprivate(set) var name = ""
    fileprivate(set) var icon: UIImage?
    fileprivate(set) var document = ""
    fileprivate(set) var summary = ""
    /// the last line an update brought
    fileprivate(set) var info = ""
    fileprivate(set) var isOpening = false
    @ObservationIgnored fileprivate var path: String?
    /// the last update read
    @ObservationIgnored fileprivate var serial: Int?
    @ObservationIgnored fileprivate var refresh: Task<Void, Never>?

    init(place: WebxdcPlace) {
        self.place = place
    }

    var lines: [String] {
        [[document, summary].filter { !$0.isEmpty }.joined(separator: " · "), info].filter { !$0.isEmpty }
    }
}

/// the apps in chats: their cards, the one that runs, and what they keep on this device (anotherim-js state/webxdc.ts)
@MainActor
final class WebxdcHost {
    private let api: () throws -> TackyAPI
    private let logger: AppLogger
    private let defaults: UserDefaults
    private let joinPatience: Duration
    private var cards: [WebxdcPlace: WebxdcCard] = [:]
    private(set) var running: WebxdcRunner?
    /// apps asked for since the last closing of everything: one on its way then is not opened
    private var closings = 0

    init(api: @escaping () throws -> TackyAPI, logger: AppLogger = AppLogger(), defaults: UserDefaults = .standard, joinPatience: Duration = .seconds(10)) {
        self.api = api
        self.logger = logger
        self.defaults = defaults
        self.joinPatience = joinPatience
        if !leaving.isEmpty { Task { await sweep() } }
    }

    // MARK: - Cards

    func card(_ place: WebxdcPlace) -> WebxdcCard {
        if let card = cards[place] { return card }
        let card = WebxdcCard(place: place)
        cards[place] = card
        return card
    }

    /// `path` is the app's file when it is on this device
    func read(_ card: WebxdcCard, path: String?) async {
        card.path = path
        do {
            let app = try await describe(card.place, path: path)
            show(app, on: card)
            // the document and summary are the instance's own, only the info line is looked for in the last updates
            if card.serial == nil { card.serial = max(0, app.maxSerial - 20) }
            await readInfo(card)
        } catch {
            switch WebxdcRefusal(error) {
            case .noApp: card.state = .none
            case .notDownloaded: card.state = .away
            default: card.state = .failed(Self.words(error))
            }
        }
    }

    private func show(_ app: TackyTypes.WebxdcApp, on card: WebxdcCard) {
        card.name = app.name
        card.document = app.document
        card.summary = app.summary
        if card.icon == nil { card.icon = Self.icon(app) }
        card.state = .ready
    }

    private func readInfo(_ card: WebxdcCard) async {
        let place = card.place
        guard let updates = try? await api().webxdcUpdates(place.account, chat: place.chat, app: place.app, since: card.serial ?? 0) else { return }
        card.serial = max(card.serial ?? 0, updates.last?.serial ?? 0)
        card.info = updates.last { !$0.info.isEmpty }?.info ?? card.info
        card.document = updates.last { !$0.document.isEmpty }?.document ?? card.document
        card.summary = updates.last { !$0.summary.isEmpty }?.summary ?? card.summary
    }

    /// asked without the file first: only a message libtacky takes for the app has its file handed over
    private func describe(_ place: WebxdcPlace, path: String?) async throws -> TackyTypes.WebxdcApp {
        let api = try api()
        do {
            return try await api.webxdcDescribe(place.account, chat: place.chat, app: place.app, id: place.messageID)
        } catch {
            guard WebxdcRefusal(error) == .notDownloaded, let path else { throw error }
            return try await api.webxdcDescribe(place.account, chat: place.chat, app: place.app, id: place.messageID, path: path)
        }
    }

    /// on the way into a room libtacky gives our nick there for our address, and a game would take us for another player:
    /// it opens once the room has let us in. a room without occupant ids knows us by the nick for good
    private func describeInRoom(_ place: WebxdcPlace, path: String) async throws -> TackyTypes.WebxdcApp {
        guard let room = place.room else { return try await describe(place, path: path) }
        let end = ContinuousClock.now + joinPatience
        while true {
            let isIn = try await api().mucIsJoined(place.account, jid: room)
            let app = try await describe(place, path: path)
            guard !isIn, app.selfAddr.hasPrefix("xmpp:\(room)") else { return app }
            guard ContinuousClock.now < end else {
                throw XMPPError(.unsupported, String(localized: "Rooms.status.offline", defaultValue: "Not connected"))
            }
            try await Task.sleep(for: .milliseconds(300))
        }
    }

    private static func icon(_ app: TackyTypes.WebxdcApp) -> UIImage? {
        guard !app.icon.isEmpty else { return nil }
        return PeerImageDecoder.image(from: app.icon, maxPixelSize: 192, limit: .small)
    }

    // MARK: - Running

    /// nil when it was called off meanwhile
    func open(_ card: WebxdcCard, path: String, sender: String, doors: WebxdcDoors) async throws -> WebxdcRunner? {
        guard !card.isOpening else { return nil }
        card.isOpening = true
        defer { card.isOpening = false }
        let round = closings
        let place = card.place
        let app: TackyTypes.WebxdcApp
        do {
            app = try await describeInRoom(place, path: path)
        } catch {
            if WebxdcRefusal(error) == .noApp { card.state = .none }
            throw error
        }
        show(app, on: card)
        guard app.files.count <= WebxdcRules.maxAppFiles, app.files.reduce(0, { $0 + max(0, $1.size) }) <= WebxdcRules.maxAppBytes else {
            throw XMPPError(.unsupported, String(localized: "Webxdc.error.large", defaultValue: "This app is too large to open."))
        }
        guard app.files.contains(where: { $0.name == "index.html" }) else {
            throw XMPPError(.unsupported, String(localized: "Webxdc.error.start", defaultValue: "This app has no start page."))
        }
        let api = try api()
        let encrypted = try? await api.omemoIsEnabled(place.account, jid: place.chat)
        guard round == closings else { return nil }
        running?.stop()
        if leaving.contains(place.instance) { await sweep(tries: 2) }
        guard round == closings else { return nil }
        let runner = WebxdcRunner(
            place: place, app: app, path: path, sender: sender, isEncrypted: encrypted, api: api, logger: logger, doors: doors
        )
        running = runner
        note(place)
        do {
            try await runner.start()
        } catch {
            runner.stop()
            throw error
        }
        return runner.hasEnded ? nil : runner
    }

    func closeAll() {
        closings += 1
        running?.stop()
        running = nil
    }

    static func words(_ error: any Error) -> String {
        switch WebxdcRefusal(error) {
        case .noApp: String(localized: "Webxdc.error.noApp", defaultValue: "This app cannot be opened here.")
        case .tooLarge: String(localized: "Webxdc.error.large", defaultValue: "This app is too large to open.")
        case .encrypted: String(localized: "Webxdc.error.encrypted", defaultValue: "Apps cannot run in this encrypted chat.")
        default: ErrorText.message(error)
        }
    }

    // MARK: - Events

    nonisolated static func wants(_ event: XMPPEvent) -> Bool {
        switch event.kind {
        case .webxdcUpdate, .webxdcRealtime, .messageRetracted, .omemoEnabled, .accountRemoved, .storageLocked, .storageUnlocked: true
        case .messageEdited(_, let message): !message.thread.isEmpty
        default: false
        }
    }

    /// `staysOpen`: a lock while the app was away, which the person comes back from without asking
    func handle(_ event: XMPPEvent, staysOpen: Bool = false) {
        let account = event.account?.rawValue ?? ""
        switch event.kind {
        case .webxdcUpdate(let update):
            if let running, isOf(running.place, account: update.acc, chat: update.jid, app: update.appId) { running.pump() }
            for card in cards.values where isOf(card.place, account: update.acc, chat: update.jid, app: update.appId) { refresh(card) }

        case .webxdcRealtime(let data):
            if let running, isOf(running.place, account: data.acc, chat: data.jid, app: data.appId) { running.hear(data.data) }

        case .messageRetracted(let jid, _, _, _):
            // by its id: a message of ours moves to the server's stamp once it is there
            let id = event.raw.args["id"].stringValue
            if let running, running.place.isIn(account: account, chat: jid), running.place.messageID == id { running.stop() }
            cards = cards.filter { !($0.key.isIn(account: account, chat: jid) && $0.key.messageID == id) }

        case .messageEdited(let jid, let message):
            appChanged(account: account, chat: jid, app: message.thread)

        case .omemoEnabled(let jid, let enabled):
            if let running, running.place.isIn(account: account, chat: jid), running.isEncrypted != enabled { running.stop() }
            for card in cards.values where card.place.isIn(account: account, chat: jid) { again(card) }

        case .accountRemoved:
            if running?.place.account == account { closeAll() }
            cards = cards.filter { $0.key.account != account }
            forget(account: account)

        case .storageLocked where !staysOpen:
            closeAll()
            cards = [:]

        case .storageUnlocked:
            running?.pump()

        default:
            break
        }
    }

    private func isOf(_ place: WebxdcPlace, account: String, chat: String, app: String) -> Bool {
        place.app == app && place.isIn(account: account, chat: chat)
    }

    /// the app an instance runs may be another message's now
    private func appChanged(account: String, chat: String, app: String) {
        for card in cards.values where isOf(card.place, account: account, chat: chat, app: app) { again(card) }
        guard let running, isOf(running.place, account: account, chat: chat, app: app), let api = try? api() else { return }
        Task {
            do {
                _ = try await api.webxdcDescribe(account, chat: running.place.chat, app: app, id: running.place.messageID)
            } catch {
                if WebxdcRefusal(error) == .noApp { running.stop() }
            }
        }
    }

    private func again(_ card: WebxdcCard) {
        guard card.state != .unread else { return }
        Task { await read(card, path: card.path) }
    }

    /// once a burst of updates is over
    private func refresh(_ card: WebxdcCard) {
        guard card.state == .ready else { return }
        card.refresh?.cancel()
        card.refresh = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            await self?.readInfo(card)
        }
    }

    // MARK: - What apps keep

    private static let storesKey = "webxdc.stores"
    private static let leavingKey = "webxdc.stores.leaving"

    /// by the account's digest, never its address
    private var stores: [String: [String]] {
        get { defaults.dictionary(forKey: Self.storesKey) as? [String: [String]] ?? [:] }
        set { defaults.set(newValue, forKey: Self.storesKey) }
    }

    private(set) var leaving: [String] {
        get { defaults.stringArray(forKey: Self.leavingKey) ?? [] }
        set { defaults.set(newValue, forKey: Self.leavingKey) }
    }

    private func note(_ place: WebxdcPlace) {
        let key = WebxdcRules.digest(place.account)
        if stores[key]?.contains(place.instance) != true { stores[key, default: []].append(place.instance) }
        leaving.removeAll { $0 == place.instance }
    }

    func forget(account: String) {
        leaving += stores.removeValue(forKey: WebxdcRules.digest(account)) ?? []
        Task { await sweep() }
    }

    /// start over
    func forgetAll() {
        closeAll()
        cards = [:]
        leaving += stores.values.flatMap { $0 }
        stores = [:]
        Task { await sweep() }
    }

    /// a storage goes only once its web view has; what could not go is tried again at the next start
    func sweep(tries: Int = 5) async {
        for attempt in 0 ..< tries where !leaving.isEmpty {
            if attempt > 0 { try? await Task.sleep(for: .seconds(1)) }
            for instance in leaving where await WebxdcSeal.removeStorage(instance) {
                leaving.removeAll { $0 == instance }
            }
        }
    }
}
