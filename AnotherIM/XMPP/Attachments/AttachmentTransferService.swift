import another_logger_swift
import Foundation

private struct AttachmentTransferKey: Hashable {
    let clientID: XMPPClientID
    let token: AttachmentTransferToken
}

actor AttachmentTransferService {
    private let runtime: XMPPRuntime
    private let logger: LogSink
    private var eventTask: Task<Void, Never>?
    private var workers: [AttachmentTransferKey: AttachmentTransferWorker] = [:]

    init(runtime: XMPPRuntime, logger: LogSink) {
        self.runtime = runtime
        self.logger = logger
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

        default:
            break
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
