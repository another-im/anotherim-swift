import another_logger_swift
import another_xmpp
import Foundation
import os

struct NotificationExtensionSyncWorker: Sendable {
    private let accountTimeoutNanoseconds: UInt64 = 10_000_000_000
    private let totalTimeoutNanoseconds: UInt64 = 22_000_000_000
    private let jingleWakeRecoveryTTLSeconds = 60

    private let logger = Logger(
        subsystem: "im.narayana.anotherim.ios.NotificationService",
        category: "NotificationExtensionSyncWorker"
    )

    func run() async -> NotificationExtensionSyncResult {
        let startedAt = DispatchTime.now().uptimeNanoseconds

        do {
            let vault = try AccountsVault.makeDefault()
            let store = try vault.unlockForBackground()
            let accounts = try await store.enabledAccounts()

            guard !accounts.isEmpty else {
                return NotificationExtensionSyncResult()
            }

            var result = NotificationExtensionSyncResult()

            for account in accounts {
                guard !hasExpired(startedAt: startedAt) else {
                    result.failures.append(.init(owner: account.bareJid.rawValue, reason: "NSE total timeout"))
                    break
                }

                let accountResult = await sync(account: account, applicationSupportURL: vault.applicationSupportURL)
                result.merge(accountResult)

                if !result.calls.isEmpty {
                    break
                }
            }

            return result
        } catch {
            var result = NotificationExtensionSyncResult()
            result.failures.append(.init(owner: "*", reason: String(describing: error)))
            return result
        }
    }

    private func hasExpired(startedAt: UInt64) -> Bool {
        DispatchTime.now().uptimeNanoseconds - startedAt >= totalTimeoutNanoseconds
    }

    private func sync(account: AccountRecord, applicationSupportURL: URL) async -> NotificationExtensionSyncResult {
        await withTaskGroup(of: NotificationExtensionSyncResult.self) { group in
            let accumulator = NotificationExtensionAccountAccumulator(owner: account.bareJid.rawValue)

            group.addTask {
                await runClient(
                    account: account,
                    applicationSupportURL: applicationSupportURL,
                    accumulator: accumulator
                )
            }

            group.addTask {
                try? await Task.sleep(nanoseconds: accountTimeoutNanoseconds)
                return await accumulator.snapshot()
            }

            let result = await group.next() ?? NotificationExtensionSyncResult()
            group.cancelAll()
            return result
        }
    }

    private func runClient(
        account: AccountRecord,
        applicationSupportURL: URL,
        accumulator: NotificationExtensionAccountAccumulator
    ) async -> NotificationExtensionSyncResult {
        do {
            guard let localpart = account.bareJid.localpart else {
                await accumulator.appendFailure("Invalid account JID")
                return await accumulator.snapshot()
            }

            let client = try makeClient(
                account: account,
                localpart: localpart.rawValue,
                applicationSupportURL: applicationSupportURL
            )
            let events = await client.events

            await client.dispatch(.jingle(.wakeRecoveryStarted(ttlSeconds: jingleWakeRecoveryTTLSeconds)))
            await client.dispatch(.connect)

            for await event in events {
                guard !Task.isCancelled else { break }
                let shouldStop = await handle(event: event, owner: account.bareJid.rawValue, accumulator: accumulator)
                if shouldStop { break }
            }

            await client.dispatch(.disconnect)
            return await accumulator.snapshot()
        } catch {
            await accumulator.appendFailure(String(describing: error))
            return await accumulator.snapshot()
        }
    }

    private func makeClient(
        account: AccountRecord,
        localpart: String,
        applicationSupportURL: URL
    ) throws -> XMPPClientProto {
        let credentials = ClientCredentials.userPassword(localpart, account.password)
        let config = XMPPClientConfig(
            userAgent: userAgent(),
            storageType: .sqlCipher(try account.persistentStorageMaterial(applicationSupportURL: applicationSupportURL)),
            bootstrapMode: .regular(credentials),
            logger: xmppLogger().scoped("xmpp-nse", nil)
        )

        return try makeXmppClient(jid: account.bareJid.rawValue, config: config)
    }

    private func handle(
        event: ClientEvent,
        owner: String,
        accumulator: NotificationExtensionAccountAccumulator
    ) async -> Bool {
        switch event {
        case .connection(.authenticated),
             .connection(.online):
            logger.info("NSE client connected owner=\(owner, privacy: .public)")
            return false

        case let .messages(.received(message)):
            await accumulator.append(message: makeMessageCandidate(owner: owner, message: message))
            return false

        case let .messages(.catchUpLoaded(messages)):
            for message in messages {
                await accumulator.append(message: makeMessageCandidate(owner: owner, message: message))
            }
            return false

        case let .jingle(.incomingProposal(from, sid, media)):
            await accumulator.append(call: .init(
                owner: owner,
                from: from,
                sid: sid,
                media: String(describing: media)
            ))
            return true

        default:
            return false
        }
    }

    private func makeMessageCandidate(owner: String, message: Message) -> NotificationExtensionMessageCandidate? {
        guard message.direction == .incoming else { return nil }
        guard message.retractedAt == nil else { return nil }
        guard message.body?.isEmpty == false || message.attachment != nil else { return nil }

        return NotificationExtensionMessageCandidate(
            owner: owner,
            dialogId: message.dialogId.rawValue,
            messageId: message.id,
            body: messageBody(message)
        )
    }

    private func messageBody(_ message: Message) -> String {
        if let body = message.body, !body.isEmpty {
            return body
        }

        if message.attachment != nil {
            return "Attachment"
        }

        return "New message"
    }

    private func userAgent() -> UserAgent {
        UserAgent(
            uuid: UUID().uuidString,
            software: "another.im iOS NSE",
            device: "iOS Notification Service Extension"
        )
    }

    private func xmppLogger() -> LogSink {
        let config = LoggerConfig(
            levelMap: ["*": .error],
            allow: [],
            deny: ["*"],
            trim: ["*"],
            untrim: [],
            enabledBackends: []
        )

        return another_logger_swift.makeLogger(prefix: "nse", config: config)
    }
}

private actor NotificationExtensionAccountAccumulator {
    private let owner: String
    private var calls: [NotificationExtensionCallCandidate] = []
    private var messages: Set<NotificationExtensionMessageCandidate> = []
    private var failures: [NotificationExtensionSyncFailure] = []

    init(owner: String) {
        self.owner = owner
    }

    func append(call: NotificationExtensionCallCandidate) {
        calls.append(call)
    }

    func append(message: NotificationExtensionMessageCandidate?) {
        guard let message else { return }
        messages.insert(message)
    }

    func appendFailure(_ reason: String) {
        failures.append(.init(owner: owner, reason: reason))
    }

    func snapshot(timeoutReason: String? = nil) -> NotificationExtensionSyncResult {
        var result = NotificationExtensionSyncResult(
            calls: calls,
            messages: Array(messages),
            failures: failures
        )

        if let timeoutReason, !result.hasImportantEvents {
            result.failures.append(.init(owner: owner, reason: timeoutReason))
        }

        return result
    }
}
