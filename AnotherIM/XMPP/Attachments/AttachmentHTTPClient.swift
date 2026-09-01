import Foundation

actor AttachmentHTTPClient {
    private let delegate: AttachmentURLSessionDelegate
    private let session: URLSession

    init() {
        let delegate = AttachmentURLSessionDelegate()
        self.delegate = delegate

        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForRequest = 60
        configuration.timeoutIntervalForResource = 3600
        configuration.urlCache = nil
        configuration.waitsForConnectivity = true
        session = URLSession(
            configuration: configuration,
            delegate: delegate,
            delegateQueue: delegate.queue
        )
    }

    func upload(
        ciphertextURL: URL,
        slot: HTTPUploadSlot,
        contentType: String
    ) async throws {
        var request = URLRequest(url: slot.putURL)
        request.httpMethod = "PUT"
        request.setValue(contentType, forHTTPHeaderField: "Content-Type")
        for header in slot.headers {
            request.addValue(header.value, forHTTPHeaderField: header.name)
        }
        let task = session.uploadTask(with: request, fromFile: ciphertextURL)
        try await delegate.waitForUpload(task)
    }

    func download(
        from url: URL,
        maximumByteCount: Int64
    ) async throws -> Data {
        guard maximumByteCount > 0 else {
            throw AttachmentHTTPError.invalidSize
        }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        let task = session.dataTask(with: request)
        return try await delegate.waitForDownload(
            task,
            maximumByteCount: maximumByteCount
        )
    }
}

enum AttachmentHTTPError: Error, LocalizedError {
    case invalidResponse
    case invalidSize
    case tooLarge

    var errorDescription: String? {
        switch self {
        case .invalidResponse: String(localized: .chatAttachmentsErrorInvalidServerResponse)
        case .invalidSize: String(localized: .chatAttachmentsErrorInvalidSize)
        case .tooLarge: String(localized: .chatAttachmentsErrorTooLarge)
        }
    }
}

private final class AttachmentURLSessionDelegate: NSObject, @unchecked Sendable {
    let queue: OperationQueue

    private let lock = NSLock()
    private var uploads: [Int: UploadState] = [:]
    private var downloads: [Int: DownloadState] = [:]

    override init() {
        queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        queue.qualityOfService = .utility
        super.init()
    }

    func waitForUpload(_ task: URLSessionUploadTask) async throws {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                lock.withLock {
                    uploads[task.taskIdentifier] = UploadState(
                        originalURL: task.originalRequest?.url,
                        continuation: continuation
                    )
                }
                task.resume()
            }
        } onCancel: {
            task.cancel()
        }
    }

    func waitForDownload(
        _ task: URLSessionDataTask,
        maximumByteCount: Int64
    ) async throws -> Data {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                lock.withLock {
                    downloads[task.taskIdentifier] = DownloadState(
                        maximumByteCount: maximumByteCount,
                        continuation: continuation
                    )
                }
                task.resume()
            }
        } onCancel: {
            task.cancel()
        }
    }
}

extension AttachmentURLSessionDelegate: URLSessionDataDelegate, URLSessionTaskDelegate {
    func urlSession(
        _: URLSession,
        dataTask: URLSessionDataTask,
        didReceive response: URLResponse,
        completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void
    ) {
        guard isSuccessful(response) else {
            completionHandler(.cancel)
            finishDownload(dataTask, result: .failure(AttachmentHTTPError.invalidResponse))
            return
        }
        let maximum = lock.withLock {
            downloads[dataTask.taskIdentifier]?.maximumByteCount
        }
        if
            let maximum,
            response.expectedContentLength > maximum
        {
            completionHandler(.cancel)
            finishDownload(dataTask, result: .failure(AttachmentHTTPError.tooLarge))
            return
        }
        completionHandler(.allow)
    }

    func urlSession(
        _: URLSession,
        dataTask: URLSessionDataTask,
        didReceive data: Data
    ) {
        let exceedsLimit = lock.withLock { () -> Bool in
            guard var state = downloads[dataTask.taskIdentifier] else { return false }
            let remaining = state.maximumByteCount - Int64(state.data.count)
            guard remaining >= 0, Int64(data.count) <= remaining else {
                return true
            }
            state.data.append(data)
            downloads[dataTask.taskIdentifier] = state
            return false
        }
        if exceedsLimit {
            dataTask.cancel()
            finishDownload(dataTask, result: .failure(AttachmentHTTPError.tooLarge))
        }
    }

    func urlSession(
        _: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection _: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        guard
            let url = request.url,
            url.scheme?.lowercased() == "https",
            url.user == nil,
            url.password == nil,
            url.fragment == nil
        else {
            completionHandler(nil)
            return
        }
        let isUpload = lock.withLock { uploads[task.taskIdentifier] != nil }
        if isUpload {
            let originalURL = lock.withLock { uploads[task.taskIdentifier]?.originalURL }
            guard
                let originalURL,
                request.httpMethod == "PUT",
                url.host?.lowercased() == originalURL.host?.lowercased(),
                (url.port ?? 443) == (originalURL.port ?? 443)
            else {
                completionHandler(nil)
                return
            }
        } else if request.httpMethod != "GET" {
            completionHandler(nil)
            return
        }
        completionHandler(request)
    }

    func urlSession(
        _: URLSession,
        task: URLSessionTask,
        didCompleteWithError error: (any Error)?
    ) {
        if lock.withLock({ uploads[task.taskIdentifier] != nil }) {
            let result: Result<Void, any Error>
            if let error {
                result = .failure(error)
            } else if isSuccessfulUpload(task.response) {
                result = .success(())
            } else {
                result = .failure(AttachmentHTTPError.invalidResponse)
            }
            finishUpload(task, result: result)
            return
        }

        let result: Result<Data, any Error>
        if let error {
            result = .failure(error)
        } else if isSuccessful(task.response), let data = lock.withLock({ downloads[task.taskIdentifier]?.data }) {
            result = .success(data)
        } else {
            result = .failure(AttachmentHTTPError.invalidResponse)
        }
        finishDownload(task, result: result)
    }
}

private extension AttachmentURLSessionDelegate {
    struct UploadState {
        let originalURL: URL?
        let continuation: CheckedContinuation<Void, any Error>
    }

    struct DownloadState {
        let maximumByteCount: Int64
        let continuation: CheckedContinuation<Data, any Error>
        var data = Data()
    }

    func isSuccessful(_ response: URLResponse?) -> Bool {
        guard let response = response as? HTTPURLResponse else { return false }
        return 200 ..< 300 ~= response.statusCode
    }

    func isSuccessfulUpload(_ response: URLResponse?) -> Bool {
        guard let response = response as? HTTPURLResponse else { return false }
        return response.statusCode == 201
    }

    func finishUpload(
        _ task: URLSessionTask,
        result: Result<Void, any Error>
    ) {
        let continuation = lock.withLock {
            uploads.removeValue(forKey: task.taskIdentifier)?.continuation
        }
        continuation?.resume(with: result)
    }

    func finishDownload(
        _ task: URLSessionTask,
        result: Result<Data, any Error>
    ) {
        let continuation = lock.withLock {
            downloads.removeValue(forKey: task.taskIdentifier)?.continuation
        }
        continuation?.resume(with: result)
    }
}
