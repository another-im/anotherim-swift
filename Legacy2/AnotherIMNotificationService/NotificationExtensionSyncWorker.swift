import another_logger_swift
import another_xmpp
import Foundation
import os

struct NotificationExtensionSyncWorker {
    private let accountTimeoutNanoseconds: UInt64 = 8_000_000_000
    private let callSettleNanoseconds: UInt64 = 1_500_000_000
    private let messageSettleNanoseconds: UInt64 = 2_500_000_000
    private let idlePollNanoseconds: UInt64 = 250_000_000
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
        let accumulator = NotificationExtensionAccountAccumulator(owner: account.bareJid.rawValue)
        return await runClient(
            account: account,
            applicationSupportURL: applicationSupportURL,
            accumulator: accumulator
        )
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
            let eventTask = Task {
                for await event in events {
                    guard !Task.isCancelled else { break }
                    _ = await handle(event: event, owner: account.bareJid.rawValue, accumulator: accumulator)
                }
            }

            await client.dispatch(.jingle(.wakeRecoveryStarted(ttlSeconds: jingleWakeRecoveryTTLSeconds)))
            await client.dispatch(.connect)
            await waitForAccountEvents(accumulator: accumulator)

            eventTask.cancel()
            await client.dispatch(.disconnect)
            return await accumulator.snapshot()
        } catch {
            await accumulator.appendFailure(String(describing: error))
            return await accumulator.snapshot()
        }
    }

    private func waitForAccountEvents(accumulator: NotificationExtensionAccountAccumulator) async {
        let startedAt = DispatchTime.now().uptimeNanoseconds

        while DispatchTime.now().uptimeNanoseconds - startedAt < accountTimeoutNanoseconds {
            if await accumulator.hasCalls {
                try? await Task.sleep(nanoseconds: callSettleNanoseconds)
                return
            }

            if await accumulator.hasMessages {
                try? await Task.sleep(nanoseconds: messageSettleNanoseconds)
                return
            }

            try? await Task.sleep(nanoseconds: idlePollNanoseconds)
        }
    }

    private func makeClient(
        account: AccountRecord,
        localpart: String,
        applicationSupportURL: URL
    ) throws -> XMPPClientProto {
        let credentials = ClientCredentials.userPassword(localpart, account.password)
        let config = try XMPPClientConfig(
            userAgent: userAgent(),
            storageType: .sqlCipher(account.persistentStorageMaterial(applicationSupportURL: applicationSupportURL)),
            bootstrapMode: .regular(credentials),
            logger: xmppLogger().scoped("xmpp-nse", nil)
        )

        return try makeXmppClient(jid: account.bareJid.rawValue, config: config)
    }

    private func handle(
        event: ClientEvent,
        owner: String,
        accumulator: NotificationExtensionAccountAccumulator
    ) async -> NotificationExtensionAccountEventOutcome {
        switch event {
        // swiftlint:disable indentation_width
        case .connection(.authenticated),
             .connection(.online):
            logger.info("NSE client connected owner=\(owner, privacy: .public)")
            return .none

        case let .messages(.received(message)):
            await accumulator.append(message: makeMessageCandidate(owner: owner, message: message))
            return .none

        case let .messages(.catchUpLoaded(messages)):
            for message in messages {
                await accumulator.append(message: makeMessageCandidate(owner: owner, message: message))
            }
            return .none

        case let .jingle(.incomingProposal(from, sid, media)):
            await accumulator.append(call: .init(
                owner: owner,
                from: from,
                sid: sid,
                media: media.rawValue
            ))
            return .callCandidateChanged

        case let .jingle(.ended(_, sid, _)),
             let .jingle(.acceptedElsewhere(sid, _)):
            await accumulator.removeCall(sid: sid)
            return .callCandidateChanged

        case .jingle(.failed(let reason)):
            await accumulator.appendFailure(reason)
            return .none

        default:
            return .none
            // swiftlint:enable indentation_width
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

private enum NotificationExtensionAccountEventOutcome {
    case none
    case callCandidateChanged
}

private actor NotificationExtensionAccountAccumulator {
    private let owner: String
    private var calls: [String: NotificationExtensionCallCandidate] = [:]
    private var messages: Set<NotificationExtensionMessageCandidate> = []
    private var failures: [NotificationExtensionSyncFailure] = []

    var hasCalls: Bool {
        !calls.isEmpty
    }

    var hasMessages: Bool {
        !messages.isEmpty
    }

    init(owner: String) {
        self.owner = owner
    }

    func append(call: NotificationExtensionCallCandidate) {
        calls[call.sid] = call
    }

    func removeCall(sid: String) {
        calls.removeValue(forKey: sid)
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
            calls: Array(calls.values),
            messages: Array(messages),
            failures: failures
        )

        if let timeoutReason, !result.hasImportantEvents {
            result.failures.append(.init(owner: owner, reason: timeoutReason))
        }

        return result
    }
}
