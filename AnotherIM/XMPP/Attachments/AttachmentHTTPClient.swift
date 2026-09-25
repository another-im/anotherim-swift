import Foundation

/// The HTTPS half of a share: the XEP-0363 PUT and the GET, on one
/// ephemeral `URLSession`, with progress and a byte cap the caller sets.
///
/// Redirects are followed only to `https://` without credentials or a
/// fragment; an upload follows only to the same host and port with the PUT
/// kept, a download only with a GET. Nothing is cached by the session: the
/// store (`AttachmentStore`) is the cache.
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

    /// PUT the file's bytes into the slot; `headers` are the slot's own,
    /// `contentType` ours. A 200 or 201 is success (XEP-0363 says 201).
    func upload(
        fileURL: URL,
        to putURL: URL,
        headers: [(name: String, value: String)],
        contentType: String,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws {
        var request = URLRequest(url: putURL)
        request.httpMethod = "PUT"
        for header in headers {
            request.setValue(header.value, forHTTPHeaderField: header.name)
        }
        request.setValue(contentType, forHTTPHeaderField: "Content-Type")
        let task = session.uploadTask(with: request, fromFile: fileURL)
        try await delegate.waitForUpload(task, onProgress: onProgress)
    }

    /// GET the bytes into `destinationURL` (replacing it). `maximumByteCount`
    /// of 0 means no cap; a cap stops the transfer as soon as the announced
    /// length or the bytes written exceed it, with `.tooLarge`.
    func download(
        from url: URL,
        to destinationURL: URL,
        maximumByteCount: Int64,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws {
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        let task = session.downloadTask(with: request)
        try await delegate.waitForDownload(
            task,
            destinationURL: destinationURL,
            maximumByteCount: maximumByteCount,
            onProgress: onProgress
        )
    }
}

enum AttachmentHTTPError: Error, LocalizedError, Equatable {
    case invalidResponse
    case invalidSize
    case tooLarge
    case cancelled

    var errorDescription: String? {
        switch self {
        case .invalidResponse: String(localized: .chatAttachmentsErrorInvalidServerResponse)
        case .invalidSize: String(localized: .chatAttachmentsErrorInvalidSize)
        case .tooLarge: String(localized: .chatAttachmentsErrorTooLarge)
        case .cancelled: String(localized: .globalCancel)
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

    func waitForUpload(_ task: URLSessionUploadTask, onProgress: @escaping @Sendable (Double) -> Void) async throws {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                lock.withLock {
                    uploads[task.taskIdentifier] = UploadState(
                        originalURL: task.originalRequest?.url,
                        onProgress: onProgress,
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
        _ task: URLSessionDownloadTask,
        destinationURL: URL,
        maximumByteCount: Int64,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                lock.withLock {
                    downloads[task.taskIdentifier] = DownloadState(
                        destinationURL: destinationURL,
                        maximumByteCount: maximumByteCount,
                        onProgress: onProgress,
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

extension AttachmentURLSessionDelegate: URLSessionDownloadDelegate, URLSessionTaskDelegate {
    func urlSession(
        _: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData _: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        let (maximum, onProgress) = lock.withLock { () -> (Int64, (@Sendable (Double) -> Void)?) in
            guard let state = downloads[downloadTask.taskIdentifier] else { return (0, nil) }
            return (state.maximumByteCount, state.onProgress)
        }
        guard let onProgress else { return }
        if maximum > 0, totalBytesWritten > maximum || totalBytesExpectedToWrite > maximum {
            markDownloadTooLarge(downloadTask)
            downloadTask.cancel()
            return
        }
        if totalBytesExpectedToWrite > 0 {
            onProgress(min(1, max(0, Double(totalBytesWritten) / Double(totalBytesExpectedToWrite))))
        } else {
            onProgress(0)
        }
    }

    func urlSession(
        _: URLSession,
        downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {
        // The file at `location` goes when this returns: move it now.
        let destinationURL = lock.withLock { downloads[downloadTask.taskIdentifier]?.destinationURL }
        guard let destinationURL else { return }
        guard isSuccessful(downloadTask.response) else {
            markDownload(downloadTask, error: AttachmentHTTPError.invalidResponse)
            return
        }
        do {
            try? FileManager.default.removeItem(at: destinationURL)
            try FileManager.default.moveItem(at: location, to: destinationURL)
            lock.withLock {
                downloads[downloadTask.taskIdentifier]?.moved = true
            }
        } catch {
            markDownload(downloadTask, error: error)
        }
    }

    func urlSession(
        _: URLSession,
        task: URLSessionTask,
        didSendBodyData _: Int64,
        totalBytesSent: Int64,
        totalBytesExpectedToSend: Int64
    ) {
        let onProgress = lock.withLock { uploads[task.taskIdentifier]?.onProgress }
        guard let onProgress, totalBytesExpectedToSend > 0 else { return }
        onProgress(min(1, max(0, Double(totalBytesSent) / Double(totalBytesExpectedToSend))))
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
        let originalUploadURL = lock.withLock { uploads[task.taskIdentifier]?.originalURL }
        let isUpload = lock.withLock { uploads[task.taskIdentifier] != nil }
        if isUpload {
            guard
                let originalUploadURL,
                request.httpMethod == "PUT",
                url.host?.lowercased() == originalUploadURL.host?.lowercased(),
                (url.port ?? 443) == (originalUploadURL.port ?? 443)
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
                result = .failure(Self.mapCancellation(error))
            } else if isSuccessfulUpload(task.response) {
                result = .success(())
            } else {
                result = .failure(AttachmentHTTPError.invalidResponse)
            }
            finishUpload(task, result: result)
            return
        }

        let state = lock.withLock { downloads[task.taskIdentifier] }
        guard let state else { return }
        let result: Result<Void, any Error>
        if let failure = state.failure {
            result = .failure(failure)
        } else if let error {
            result = .failure(Self.mapCancellation(error))
        } else if state.moved, isSuccessful(task.response) {
            result = .success(())
        } else {
            result = .failure(AttachmentHTTPError.invalidResponse)
        }
        finishDownload(task, result: result)
    }
}

private extension AttachmentURLSessionDelegate {
    struct UploadState {
        let originalURL: URL?
        let onProgress: @Sendable (Double) -> Void
        let continuation: CheckedContinuation<Void, any Error>
    }

    struct DownloadState {
        let destinationURL: URL
        let maximumByteCount: Int64
        let onProgress: @Sendable (Double) -> Void
        let continuation: CheckedContinuation<Void, any Error>
        var moved = false
        var failure: (any Error)?
    }

    static func mapCancellation(_ error: any Error) -> any Error {
        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain, nsError.code == NSURLErrorCancelled {
            return AttachmentHTTPError.cancelled
        }
        return error
    }

    func isSuccessful(_ response: URLResponse?) -> Bool {
        guard let response = response as? HTTPURLResponse else { return false }
        return 200 ..< 300 ~= response.statusCode
    }

    func isSuccessfulUpload(_ response: URLResponse?) -> Bool {
        guard let response = response as? HTTPURLResponse else { return false }
        return response.statusCode == 200 || response.statusCode == 201
    }

    func markDownloadTooLarge(_ task: URLSessionTask) {
        markDownload(task, error: AttachmentHTTPError.tooLarge)
    }

    func markDownload(_ task: URLSessionTask, error: any Error) {
        lock.withLock {
            guard downloads[task.taskIdentifier]?.failure == nil else { return }
            downloads[task.taskIdentifier]?.failure = error
        }
    }

    func finishUpload(_ task: URLSessionTask, result: Result<Void, any Error>) {
        let continuation = lock.withLock {
            uploads.removeValue(forKey: task.taskIdentifier)?.continuation
        }
        continuation?.resume(with: result)
    }

    func finishDownload(_ task: URLSessionTask, result: Result<Void, any Error>) {
        let state = lock.withLock {
            downloads.removeValue(forKey: task.taskIdentifier)
        }
        guard let state else { return }
        if case .failure = result {
            try? FileManager.default.removeItem(at: state.destinationURL)
        }
        state.continuation.resume(with: result)
    }
}
