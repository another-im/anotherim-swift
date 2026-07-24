import another_logger_swift
import Foundation

private struct AttachmentTransferKey: Hashable {
    let clientID: XMPPClientID
    let token: AttachmentTransferToken
}

actor AttachmentTransferService {
    private let runtime: XMPPRuntime
    private let logger: LogSink
    private let draftStore: AttachmentDraftStore
    private var eventTask: Task<Void, Never>?
    private var workers: [AttachmentTransferKey: AttachmentTransferWorker] = [:]

    init(runtime: XMPPRuntime, logger: LogSink, draftStore: AttachmentDraftStore) {
        self.runtime = runtime
        self.logger = logger
        self.draftStore = draftStore
    }

    func start() {
        guard eventTask == nil else { return }
        let runtime = runtime
        eventTask = Task { [weak self] in
            let events = await runtime.events()
            for await event in events {
                guard !Task.isCancelled else { return }
                await self?.consume(event)
            }
        }
    }
}

private extension AttachmentTransferService {
    func consume(_ event: XMPPEvent) async {
        switch event.kind {
        case .attachmentTransferRequested(let request):
            guard let account = event.account else {
                log("request without account", event.clientID, request.token)
                return
            }
            await start(request, clientID: event.clientID, account: account)

        case .attachmentTransferCancelRequested(let token):
            workers[AttachmentTransferKey(clientID: event.clientID, token: token)]?.cancel()

        case .sessionReady:
            guard let account = event.account else { return }
            for localID in await draftStore.recoverSubmittedLocalIDs(account: account) {
                _ = try? await runtime.loadMessageDetail(localID, account: account)
            }

        case .messageChanged(let change):
            guard
                let account = event.account,
                await draftStore.contains(localID: change.localID, account: account)
            else {
                return
            }
            _ = try? await runtime.loadMessageDetail(change.localID, account: account)

        case .messageDetailLoaded(let message):
            await finishDraftPreparation(message, account: event.account)

        default:
            break
        }
    }

    func finishDraftPreparation(_ message: MessageSnapshot, account: BareJID?) async {
        guard
            let account,
            message.direction == .outbound,
            await draftStore.contains(localID: message.localID, account: account)
        else {
            return
        }
        let preparationFinished = !message.attachments.isEmpty
            && message.attachments.allSatisfy { attachment in
                attachment.preparation == .done || attachment.preparation == .failed
            }
        let rejectedBeforePreparation = message.attachments.isEmpty
            && message.delivery == .failed
        if preparationFinished || rejectedBeforePreparation {
            await draftStore.releaseDraft(localID: message.localID, account: account)
        }
    }

    func start(_ request: AttachmentTransferRequest, clientID: XMPPClientID, account: BareJID) async {
        let key = AttachmentTransferKey(clientID: clientID, token: request.token)
        guard workers[key] == nil else {
            log("duplicate request", clientID, request.token)
            return
        }

        do {
            let worker = try AttachmentTransferWorker(
                request: request,
                account: account,
                runtime: runtime,
                logger: logger,
                onTerminal: { [weak self] in
                    await self?.removeWorker(for: key)
                }
            )
            workers[key] = worker
            worker.start()
        } catch let error as AttachmentTransferWorkerError {
            _ = try? await runtime.respondToAttachmentTransfer(
                .failed(error.failure),
                for: request.token,
                account: account
            )
            log("request rejected: \(error)", clientID, request.token)
        } catch {
            _ = try? await runtime.respondToAttachmentTransfer(
                .failed(.internalFailure),
                for: request.token,
                account: account
            )
            log("request rejected: \(error.localizedDescription)", clientID, request.token)
        }
    }

    func removeWorker(for key: AttachmentTransferKey) {
        workers.removeValue(forKey: key)
    }

    func log(_ message: String, _ clientID: XMPPClientID, _ token: AttachmentTransferToken) {
        logger.log(
            "[attachment]",
            .error,
            message,
            [
                "client": "\(clientID.rawValue)",
                "transfer": "\(token.transferID)",
                "attachment": token.attachmentID,
                "generation": "\(token.generation)"
            ],
            nil
        )
    }
}
