import Foundation

/// The attachments' HTTPS, made by the backend (TRANSFER.md §10): the
/// XEP-0363 PUT is `http upload`, the GET `http download`, progress is
/// `http <Progress>` and a cancelled task sends `http cancel`.
///
/// Tacky makes the request with its own client -- lib/tackyhttp over rustls,
/// the platform's roots and the user's anchor -- so the account's
/// certificate answers (its pins and 7-day exceptions, CERTPIN) hold for an
/// attachment host as they do for the XMPP server, a URL must be https, an
/// upload follows a redirect only within its origin and an automatic fetch
/// only within the account's domain. The files never cross the wire: the
/// backend runs in this process and reads and writes the paths it is given.
/// This replaced `AttachmentHTTPClient` (an ephemeral `URLSession`), which
/// trusted the system store alone and knew none of those answers.
actor TackyTransfers {
    private let backend: TackyBackend
    private let api: TackyAPI
    private var watchers: [String: @Sendable (Double) -> Void] = [:]
    private var eventsTask: Task<Void, Never>?

    init(api: TackyAPI) {
        self.api = api
        backend = api.backend
    }

    deinit {
        eventsTask?.cancel()
    }

    /// PUT the file's bytes into the slot; `headers` are the slot's own,
    /// `contentType` ours. A 200 or 201 is success (XEP-0363 says 201).
    func upload(
        fileURL: URL,
        to putURL: URL,
        headers: [(name: String, value: String)],
        contentType: String,
        account: BareJID,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws {
        // A `let`: the closure below is @Sendable, and Swift 6 refuses a captured `var`.
        let named: [String: String] = headers.reduce(into: [:]) { named, header in
            if header.name.caseInsensitiveCompare("Content-Type") != .orderedSame {
                named[header.name] = header.value
            }
        }
        let reply = try await run(onProgress) { [api] id in
            try await api.httpUpload(
                id: id,
                url: putURL.absoluteString,
                path: fileURL.path,
                headers: named,
                contentType: contentType,
                acc: account.rawValue
            )
        }
        guard reply.status == 200 || reply.status == 201 else {
            throw AttachmentHTTPError.invalidResponse
        }
    }

    /// GET the bytes into `destinationURL` (replacing it). `maximumByteCount`
    /// of 0 means no cap; a cap stops the transfer as soon as the announced
    /// length or the bytes written exceed it, with `.tooLarge`. `automatic`
    /// is a fetch the app decided on: the backend keeps it, redirects
    /// included, to the account's domain unless the reader allowed any host;
    /// `sender` is who shared the file, which the backend's rule needs then,
    /// and a sticker is judged by the stickers' own switch.
    func download(
        from url: URL,
        to destinationURL: URL,
        maximumByteCount: Int64,
        account: BareJID,
        automatic: Bool,
        sender: String? = nil,
        isSticker: Bool = false,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws {
        try? FileManager.default.removeItem(at: destinationURL)
        let reply = try await run(onProgress) { [api] id in
            try await api.httpDownload(
                id: id,
                url: url.absoluteString,
                path: destinationURL.path,
                maxBytes: maximumByteCount,
                acc: account.rawValue,
                automatic: automatic,
                from: sender,
                sticker: isSticker
            )
        }
        guard 200 ..< 300 ~= reply.status, !reply.path.isEmpty else {
            try? FileManager.default.removeItem(at: destinationURL)
            throw AttachmentHTTPError.invalidResponse
        }
    }

    // MARK: - The machinery

    /// One transfer under a fresh id: its progress routed to `onProgress`,
    /// the task's cancellation sent as `http cancel`, the backend's reason
    /// mapped to an `AttachmentHTTPError`.
    private func run<Reply: Sendable>(
        _ onProgress: @escaping @Sendable (Double) -> Void,
        _ body: @Sendable (String) async throws -> Reply
    ) async throws -> Reply {
        startEventsIfNeeded()
        let id = "ios-" + UUID().uuidString
        watchers[id] = onProgress
        defer { watchers.removeValue(forKey: id) }
        do {
            return try await withTaskCancellationHandler {
                try await body(id)
            } onCancel: { [api] in
                Task { await api.httpCancel(id) }
            }
        } catch let error as TackyError {
            throw Self.mapped(error)
        }
    }

    /// The backend's events, read while they come. A restarted backend
    /// (Retry after `backend Dead`) ends the old stream: the loop lets go of
    /// its task then, and the next transfer subscribes to the new one -- the
    /// task stayed set and a retried download showed no progress (audit
    /// 2026-11-12, #18).
    private func startEventsIfNeeded() {
        guard eventsTask == nil else { return }
        let backend = backend
        eventsTask = Task { [weak self] in
            let events = await backend.events()
            for await event in events {
                guard !Task.isCancelled else { return }
                guard let progress = event.decode(TackyTypes.HttpProgressEvent.self) else { continue }
                await self?.deliver(progress)
            }
            await self?.eventsEnded()
        }
    }

    private func eventsEnded() {
        eventsTask = nil
    }

    private func deliver(_ progress: TackyTypes.HttpProgressEvent) {
        guard let watcher = watchers[progress.id] else { return }
        if progress.total > 0 {
            watcher(min(1, max(0, Double(progress.loaded) / Double(progress.total))))
        } else {
            watcher(0)
        }
    }

    /// The backend's reasons, as the attachment pipeline tells them apart:
    /// the cap and a cancel are neutral ends, anything else is a failure
    /// shown in the backend's own words.
    static func mapped(_ error: TackyError) -> any Error {
        guard case .backend(let message) = error else { return error }
        switch message {
        case "too large": return AttachmentHTTPError.tooLarge
        case "cancelled": return AttachmentHTTPError.cancelled

        default:
            if message.hasPrefix("redirect refused") || message.hasPrefix("autofetch refused") {
                return AttachmentHTTPError.refused
            }
            return AttachmentHTTPError.failed(message)
        }
    }
}

enum AttachmentHTTPError: Error, LocalizedError, Equatable {
    case invalidResponse
    case invalidSize
    case tooLarge
    case cancelled
    /// An automatic fetch the backend kept to the account's domain: the URL,
    /// or a redirect, went elsewhere.
    case refused
    /// Anything else the backend reported: no route, TLS, a stall, a deadline.
    case failed(String)

    var errorDescription: String? {
        switch self {
        case .invalidResponse: String(localized: .chatAttachmentsErrorInvalidServerResponse)
        case .invalidSize: String(localized: .chatAttachmentsErrorInvalidSize)
        case .tooLarge: String(localized: .chatAttachmentsErrorTooLarge)
        case .cancelled: String(localized: .globalCancel)

        case .refused: String(
            localized: "Chat.attachments.error.refused",
            defaultValue: "The file is on a server outside your account's domain; tap to load it anyway."
        )

        case .failed(let message): message
        }
    }
}
