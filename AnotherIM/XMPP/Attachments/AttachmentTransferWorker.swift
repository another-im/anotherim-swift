import another_logger_swift
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

final class AttachmentTransferWorker: NSObject, @unchecked Sendable {
    private let request: AttachmentTransferRequest
    private let endpoint: AttachmentTransferEndpoint
    private let account: BareJID
    private let runtime: XMPPRuntime
    private let logger: LogSink
    private let onTerminal: @Sendable () async -> Void
    private let delegateQueue: OperationQueue
    private let lock = NSLock()

    private var session: URLSession?
    private var task: URLSessionTask?
    private var destinationHandle: FileHandle?
    private var transferredByteCount: UInt64 = 0
    private var reportedByteCount: UInt64 = 0
    private var responseTask: Task<Void, Never>?
    private var cancellationRequested = false
    private var terminal = false

    init(
        request: AttachmentTransferRequest,
        account: BareJID,
        runtime: XMPPRuntime,
        logger: LogSink,
        onTerminal: @escaping @Sendable () async -> Void
    ) throws {
        self.request = request
        endpoint = try AttachmentTransferEndpoint(request)
        self.account = account
        self.runtime = runtime
        self.logger = logger
        self.onTerminal = onTerminal
        delegateQueue = OperationQueue()
        delegateQueue.maxConcurrentOperationCount = 1
        delegateQueue.qualityOfService = .utility
        super.init()

        if case .download = endpoint {
            destinationHandle = try Self.createPrivateFile(at: request.destinationURI)
        }
    }

    func start() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForRequest = 60
        configuration.timeoutIntervalForResource = 3600
        configuration.urlCache = nil
        #if canImport(Darwin)
            configuration.waitsForConnectivity = true
        #endif

        let session = URLSession(
            configuration: configuration,
            delegate: self,
            delegateQueue: delegateQueue
        )
        let task = makeTask(session: session)

        lock.withLock {
            self.session = session
            self.task = task
        }

        task.resume()
    }

    func cancel() {
        let task = lock.withLock { () -> URLSessionTask? in
            guard !terminal else { return nil }
            cancellationRequested = true
            return self.task
        }
        task?.cancel()
    }
}

extension AttachmentTransferWorker: URLSessionDataDelegate, URLSessionTaskDelegate {
    func urlSession(
        _ _: URLSession,
        dataTask: URLSessionDataTask,
        didReceive response: URLResponse,
        completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void
    ) {
        guard isSuccessful(response) else {
            completionHandler(.cancel)
            finish(.failed(.transport))
            return
        }
        completionHandler(.allow)
    }

    func urlSession(_ _: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard request.kind == .download else { return }

        do {
            try destinationHandle?.write(contentsOf: data)
            let byteCount = addTransferredBytes(UInt64(data.count))
            if request.byteCount > 0, byteCount > request.byteCount {
                dataTask.cancel()
                finish(.failed(.transport))
                return
            }
            reportProgress(byteCount)
        } catch {
            dataTask.cancel()
            finish(.failed(.internalFailure))
        }
    }

    func urlSession(
        _ _: URLSession,
        task: URLSessionTask,
        didSendBodyData _: Int64,
        totalBytesSent: Int64,
        totalBytesExpectedToSend _: Int64
    ) {
        guard request.kind == .upload, totalBytesSent >= 0 else { return }
        let byteCount = setTransferredBytes(UInt64(totalBytesSent))
        reportProgress(byteCount)
    }

    func urlSession(
        _ _: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection _: HTTPURLResponse,
        newRequest: URLRequest,
        completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        completionHandler(allowsRedirect(newRequest, from: task) ? newRequest : nil)
    }

    func urlSession(_ _: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        if let error {
            finish(wasCancellationRequested() ? .cancelled : .failed(failure(for: error)))
            return
        }
        guard isSuccessful(task.response) else {
            finish(.failed(.transport))
            return
        }

        do {
            try closeDestination()
            if request.kind == .upload, task.countOfBytesSent >= 0 {
                setTransferredBytes(UInt64(task.countOfBytesSent))
            }
            let byteCount = currentTransferredBytes()
            guard request.byteCount == 0 || byteCount == request.byteCount else {
                finish(.failed(.transport))
                return
            }
            finish(.completed(byteCount))
        } catch {
            finish(.failed(.internalFailure))
        }
    }
}

enum AttachmentTransferWorkerError: Error, CustomStringConvertible {
    case invalidRemoteURI
    case invalidSource
    case invalidDestination
    case duplicateHeader

    var failure: AttachmentTransferFailure {
        switch self {
        case .invalidRemoteURI, .duplicateHeader:
            .transport

        case .invalidSource, .invalidDestination:
            .internalFailure
        }
    }

    var description: String {
        switch self {
        case .invalidRemoteURI: "invalid remote URI"
        case .invalidSource: "invalid source file"
        case .invalidDestination: "invalid destination file"
        case .duplicateHeader: "duplicate HTTP header"
        }
    }
}

private enum AttachmentTransferEndpoint {
    case upload(source: URL, destination: URL)
    case download(source: URL)

    init(_ request: AttachmentTransferRequest) throws {
        switch request.kind {
        case .upload:
            guard
                request.byteCount > 0,
                Self.regularFileSize(request.sourceURI) == request.byteCount
            else {
                throw AttachmentTransferWorkerError.invalidSource
            }
            guard
                request.contentType?.isEmpty == false,
                let destination = Self.secureRemoteURL(request.destinationURI)
            else {
                throw AttachmentTransferWorkerError.invalidRemoteURI
            }
            var headerNames = Set<String>()
            for header in request.headers {
                guard headerNames.insert(header.name.lowercased()).inserted else {
                    throw AttachmentTransferWorkerError.duplicateHeader
                }
            }
            self = .upload(
                source: URL(fileURLWithPath: request.sourceURI),
                destination: destination
            )

        case .download:
            guard let source = Self.secureRemoteURL(request.sourceURI) else {
                throw AttachmentTransferWorkerError.invalidRemoteURI
            }
            self = .download(source: source)
        }
    }

    private static func secureRemoteURL(_ value: String) -> URL? {
        guard
            let url = URL(string: value),
            url.scheme?.lowercased() == "https",
            url.host?.isEmpty == false,
            url.fragment == nil
        else {
            return nil
        }
        return url
    }

    private static func regularFileSize(_ path: String) -> UInt64? {
        var status = stat()
        guard lstat(path, &status) == 0 else { return nil }
        guard status.st_mode & S_IFMT == S_IFREG, status.st_size >= 0 else { return nil }
        return UInt64(status.st_size)
    }
}

private extension AttachmentTransferWorker {
    func makeTask(session: URLSession) -> URLSessionTask {
        switch endpoint {
        case .upload(let source, let destination):
            var urlRequest = URLRequest(url: destination)
            urlRequest.httpMethod = "PUT"
            urlRequest.setValue(request.contentType, forHTTPHeaderField: "Content-Type")
            for header in request.headers {
                urlRequest.addValue(header.value, forHTTPHeaderField: header.name)
            }
            return session.uploadTask(with: urlRequest, fromFile: source)

        case .download(let source):
            var urlRequest = URLRequest(url: source)
            urlRequest.httpMethod = "GET"
            urlRequest.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
            return session.dataTask(with: urlRequest)
        }
    }

    static func createPrivateFile(at path: String) throws -> FileHandle {
        let descriptor = open(
            path,
            O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW,
            S_IRUSR | S_IWUSR
        )
        guard descriptor >= 0 else {
            throw AttachmentTransferWorkerError.invalidDestination
        }
        guard fchmod(descriptor, S_IRUSR | S_IWUSR) == 0 else {
            close(descriptor)
            unlink(path)
            throw AttachmentTransferWorkerError.invalidDestination
        }
        return FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
    }

    func isSuccessful(_ response: URLResponse?) -> Bool {
        guard let response = response as? HTTPURLResponse else { return false }
        return 200 ..< 300 ~= response.statusCode
    }

    func allowsRedirect(_ redirectedRequest: URLRequest, from task: URLSessionTask) -> Bool {
        guard
            let redirectedURL = redirectedRequest.url,
            redirectedURL.scheme?.lowercased() == "https"
        else {
            return false
        }
        guard request.kind == .upload else {
            return redirectedRequest.httpMethod == "GET"
        }
        guard let originalURL = task.originalRequest?.url else { return false }
        return redirectedRequest.httpMethod == "PUT"
            && redirectedURL.host?.lowercased() == originalURL.host?.lowercased()
            && (redirectedURL.port ?? 443) == (originalURL.port ?? 443)
    }

    func failure(for error: any Error) -> AttachmentTransferFailure {
        guard let error = error as? URLError else { return .internalFailure }
        switch error.code {
        case .timedOut:
            return .timeout

        case .cancelled, .networkConnectionLost, .notConnectedToInternet:
            return .interrupted

        default:
            return .transport
        }
    }

    func addTransferredBytes(_ byteCount: UInt64) -> UInt64 {
        lock.withLock {
            transferredByteCount &+= byteCount
            return transferredByteCount
        }
    }

    @discardableResult
    func setTransferredBytes(_ byteCount: UInt64) -> UInt64 {
        lock.withLock {
            transferredByteCount = max(transferredByteCount, byteCount)
            return transferredByteCount
        }
    }

    func reportProgress(_ byteCount: UInt64) {
        let shouldReport = lock.withLock {
            guard !terminal, byteCount > reportedByteCount else { return false }
            guard byteCount == request.byteCount || byteCount - reportedByteCount >= 65_536 else {
                return false
            }
            reportedByteCount = byteCount
            return true
        }
        if shouldReport {
            enqueue(.progress(byteCount), terminal: false)
        }
    }

    func currentTransferredBytes() -> UInt64 {
        lock.withLock { transferredByteCount }
    }

    func wasCancellationRequested() -> Bool {
        lock.withLock { cancellationRequested }
    }

    func closeDestination() throws {
        let handle = lock.withLock {
            defer { destinationHandle = nil }
            return destinationHandle
        }
        guard let handle else { return }
        try handle.synchronize()
        try handle.close()
    }

    func finish(_ response: AttachmentTransferResponse) {
        let session = lock.withLock { () -> URLSession? in
            guard !terminal else { return nil }
            terminal = true
            return self.session
        }
        guard let session else { return }

        if request.kind == .download, !response.isCompleted {
            try? closeDestination()
            unlink(request.destinationURI)
        }
        session.finishTasksAndInvalidate()
        enqueue(response, terminal: true)
    }

    func enqueue(_ response: AttachmentTransferResponse, terminal: Bool) {
        guard lock.withLock({ !self.terminal || terminal }) else { return }
        let previousTask = responseTask
        let runtime = runtime
        let account = account
        let token = request.token
        let onTerminal = onTerminal
        let logger = logger
        responseTask = Task {
            await previousTask?.value
            do {
                _ = try await runtime.respondToAttachmentTransfer(response, for: token, account: account)
            } catch {
                logger.log(
                    "[attachment]",
                    .error,
                    "transfer response failed",
                    [
                        "account": account.rawValue,
                        "transfer": "\(token.transferID)",
                        "attachment": token.attachmentID,
                        "error": error.localizedDescription
                    ],
                    nil
                )
            }
            if terminal {
                await onTerminal()
            }
        }
    }
}

private extension AttachmentTransferResponse {
    var isCompleted: Bool {
        if case .completed = self {
            return true
        }
        return false
    }
}
