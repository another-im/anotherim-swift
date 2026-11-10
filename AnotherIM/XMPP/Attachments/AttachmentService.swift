import CryptoKit
import Foundation

/// The attachment pipeline over the backend's rows (TACKY-MIGRATION.md §2,
/// D5; porting guide C15/C16).
///
/// The division of labour is the JS client's: every step that is XMPP is
/// the backend's -- the XEP-0363 slot (`message upload_slot`), the share
/// and its row (`message send_file`), every status after -- and so are the
/// PUT and the GET (`http upload` / `http download` through
/// `TackyTransfers`: Tacky's client over rustls, with the account's
/// certificate answers and its redirect rules). The app keeps the crypto
/// and the files: the XEP-0454 cipher (`AttachmentCipher`), the on-disk
/// cache (`AttachmentStore`) and the policy about which files to fetch
/// without being asked. The FFI crate's transaction log is gone: an
/// upload that dies with the app is a `PendingUpload` that never comes
/// back, as in the JS client, and the reader picks the file again.
///
/// Downloads are keyed by the file's `https://` URL, so one copy serves
/// every message quoting it and an `aesgcm://` share is fetched in its
/// `https://` form. The event stream names an attachment by the row's own
/// `url` string, which is what a bubble has in hand.
actor AttachmentService { // swiftlint:disable:this type_body_length
    /// The most an encrypted file may be: it is decrypted through memory.
    private static let encryptedByteLimit: Int64 = 256 * 1024 * 1024

    private struct Key: Hashable, Sendable {
        let account: BareJID
        let storeKey: String
    }

    private struct UploadKey: Hashable, Sendable {
        let account: BareJID
        let id: String
    }

    private struct Download {
        let id: UUID
        let url: String
        let automatic: Bool
        let task: Task<Void, Never>
    }

    private struct Upload {
        var pending: PendingUpload
        let picked: PickedAttachment
        /// Sent attached to the file (XEP-0367) when it goes out on its own.
        var caption: String?
        let createdAt: Date
        var task: Task<Uploaded, any Error>?
    }

    /// A file on the upload service, not yet sent.
    private struct Uploaded {
        let picked: PickedAttachment
        let url: String
        let thumb: AttachmentThumbnail?
        /// The plaintext's SHA-256, base64; nil for an encrypted share.
        let hash: String?
    }

    private let runtime: XMPPRuntime
    private let logger: AppLogger
    private let store: AttachmentStore
    private let http: TackyTransfers

    private var policy: AttachmentAutomaticDownloadPolicy
    private var network: AttachmentAutomaticDownloadNetwork = .cellular
    private var states: [Key: AttachmentState] = [:]
    private var downloads: [Key: Download] = [:]
    private var uploads: [UploadKey: Upload] = [:]
    private var suspendedAccounts = Set<BareJID>()
    private var subscribers: [UUID: AsyncStream<AttachmentEvent>.Continuation] = [:]
    private var runtimeEventTask: Task<Void, Never>?
    private var started = false

    init(
        runtime: XMPPRuntime,
        logger: AppLogger,
        store: AttachmentStore,
        automaticDownloadPolicy: AttachmentAutomaticDownloadPolicy
    ) {
        self.runtime = runtime
        http = TackyTransfers(api: runtime.api)
        self.logger = logger
        self.store = store
        policy = automaticDownloadPolicy
    }

    // MARK: - Lifecycle

    func start() async {
        guard !started else { return }
        started = true
        let runtime = runtime
        runtimeEventTask = Task { [weak self] in
            // Only the two kinds acted on below wake the service.
            let events = await runtime.events { event in
                switch event.kind {
                case .storageLocked, .accountRemoved: return true
                default: return false
                }
            }
            for await event in events {
                guard !Task.isCancelled, let self else { return }
                switch event.kind {
                case .storageLocked:
                    await self.lock()

                case .accountRemoved:
                    if let account = event.account {
                        await self.removeAccount(account)
                    }

                default:
                    break
                }
            }
        }
    }

    /// The store is locking: stop every transfer and forget what is known.
    /// Files stay on disk under data protection; states are re-read from
    /// the store when the screens come back.
    func lock() async {
        let accounts = Set(downloads.keys.map(\.account)).union(uploads.keys.map(\.account))
        for account in accounts {
            await cancelTransfers(for: account, dropUploads: true)
        }
        states.removeAll()
    }

    func resumeAccount(_ account: BareJID) async {
        suspendedAccounts.remove(account)
        await store.pruneTemporaryFiles(account: account)
    }

    /// The account went offline or was disabled: its downloads go back to
    /// "not loaded", its uploads fail with a retry offered.
    func suspendAccount(_ account: BareJID) async {
        suspendedAccounts.insert(account)
        await cancelTransfers(for: account, dropUploads: false)
    }

    func removeAccount(_ account: BareJID) async {
        suspendedAccounts.insert(account)
        await cancelTransfers(for: account, dropUploads: true)
        states = states.filter { $0.key.account != account }
        await store.removeAccount(account)
    }

    func setAutomaticDownloadPolicy(_ policy: AttachmentAutomaticDownloadPolicy) async {
        guard self.policy != policy else { return }
        let previous = automaticMaximumByteCount
        self.policy = policy
        if restricts(from: previous) {
            await cancelAutomaticDownloads()
        }
    }

    func setAutomaticDownloadNetwork(_ network: AttachmentAutomaticDownloadNetwork) async {
        guard self.network != network else { return }
        let previous = automaticMaximumByteCount
        self.network = network
        if restricts(from: previous) {
            await cancelAutomaticDownloads()
        }
    }

    // MARK: - Events

    func events() -> AsyncStream<AttachmentEvent> {
        let id = UUID()
        let (stream, continuation) = AsyncStream<AttachmentEvent>.makeStream(bufferingPolicy: .unbounded)
        subscribers[id] = continuation
        continuation.onTermination = { [weak self] _ in
            Task { await self?.removeSubscriber(id) }
        }
        return stream
    }

    private func removeSubscriber(_ id: UUID) {
        subscribers.removeValue(forKey: id)
    }

    // MARK: - Reading

    /// Where the attachment stands: what a transfer said, else what the store has.
    func state(of attachment: TackyAttachment, account: BareJID) async -> AttachmentState {
        // A share libtacky cannot open has no URL to fetch: it says so
        // rather than offering a download that never starts.
        if !attachment.unreadable.isEmpty {
            return .failed(String(
                localized: "Chat.attachment.unreadable",
                defaultValue: "This file was encrypted in a way this app cannot open."
            ))
        }
        let key = Key(account: account, storeKey: AttachmentStore.key(for: attachment.url))
        if let state = states[key] {
            if case .loaded(let fileURL, _) = state, !FileManager.default.fileExists(atPath: fileURL.path) {
                states.removeValue(forKey: key)
                return .notLoaded
            }
            return state
        }
        if let fileURL = await store.fileURL(key: key.storeKey, account: account) {
            let state = AttachmentState.loaded(fileURL: fileURL, previewURL: await store.previewURL(key: key.storeKey, account: account))
            states[key] = state
            return state
        }
        return .notLoaded
    }

    /// The loaded bytes with a name and type, for a share sheet.
    func content(of attachment: TackyAttachment, account: BareJID) async throws -> AttachmentContent {
        guard case .loaded(let fileURL, _) = await state(of: attachment, account: account) else {
            throw XMPPError(.notFound, String(localized: .chatAttachmentsErrorUnavailable))
        }
        let metadata = await store.metadata(key: AttachmentStore.key(for: attachment.url), account: account)
        let data = try Data(contentsOf: fileURL, options: .mappedIfSafe)
        return AttachmentContent(
            data: data,
            name: metadata?.name ?? AttachmentNaming.displayName(for: attachment),
            mediaType: metadata?.mediaType ?? AttachmentNaming.mediaType(for: attachment)
        )
    }

    // MARK: - Downloading

    /// Make sure the attachment is on disk, or get it, and return once the
    /// download has ended (`state(of:)` then says `.loaded` or why not).
    /// `automatic` is a fetch the app decided on (drawing a bubble) and is
    /// subject to the autofetch switch and the size cap of the current
    /// network; one the reader asked for is not. Calling this again is free:
    /// a file in hand answers at once and one in flight is joined.
    func fetch(_ attachment: TackyAttachment, account: BareJID, chat _: BareJID, automatic: Bool) async {
        if automatic {
            guard policy.enabled else { return }
        }
        guard let task = await startFetch(attachment, account: account, automatic: automatic) else { return }
        await task.value
    }

    /// The autofetch rule for a message just drawn or just arrived: your own
    /// sends are exempt from the switch and the contact rule (the file is
    /// yours), everyone else's need the switch on and a roster entry; the
    /// size cap of the current network applies to all of them.
    func autoFetchIfAllowed(_ message: TackyMessage, account: BareJID, chat: BareJID, isContact: Bool) async {
        // A sticker that moves (video, Lottie) is never fetched: it is drawn still.
        let attachments = message.attachments.filter {
            $0.isFetchable && (!$0.isSticker || StickerRules.isStill(mime: $0.mime, url: $0.url))
        }
        guard !attachments.isEmpty else { return }
        if !message.isOutgoing {
            guard policy.enabled, isContact else { return }
        }
        let sender = Self.sender(of: message, account: account, chat: chat)
        for attachment in attachments {
            _ = await startFetch(attachment, account: account, automatic: true, sender: sender)
        }
    }

    func cancel(_ attachment: TackyAttachment, account: BareJID) async {
        let key = Key(account: account, storeKey: AttachmentStore.key(for: attachment.url))
        guard let download = downloads.removeValue(forKey: key) else { return }
        download.task.cancel()
        _ = await download.task.value
        publish(key, url: download.url, state: .notLoaded)
    }

    /// Delete from cache: stop it, drop the file and the preview, back to "Tap to load".
    func remove(_ attachment: TackyAttachment, account: BareJID) async {
        await cancel(attachment, account: account)
        let key = Key(account: account, storeKey: AttachmentStore.key(for: attachment.url))
        await store.remove(key: key.storeKey, account: account)
        publish(key, url: attachment.url, state: .notLoaded)
    }

    /// The download in flight for the attachment, started here or earlier;
    /// `nil` when nothing needs doing or the policy says no.
    private func startFetch(_ attachment: TackyAttachment, account: BareJID, automatic: Bool, sender: String? = nil) async -> Task<Void, Never>? {
        guard attachment.isFetchable, let httpsURL = attachment.httpsURL else { return nil }
        guard !suspendedAccounts.contains(account) else { return nil }
        let key = Key(account: account, storeKey: AttachmentStore.key(for: attachment.url))
        if let running = downloads[key] { return running.task }
        if case .loaded = await state(of: attachment, account: account) { return nil }
        if let running = downloads[key] { return running.task }

        var cap: Int64 = 0
        if automatic {
            cap = automaticMaximumByteCount
            if attachment.size > 0, attachment.size > cap { return nil }
        }
        if attachment.isEncryptedShare {
            guard AttachmentCipher.parse(attachment.url) != nil else {
                publish(key, url: attachment.url, state: .failed(AttachmentCipher.CipherError.badFragment.localizedDescription))
                return nil
            }
            let encryptedCap = Self.encryptedByteLimit
            cap = cap == 0 ? encryptedCap : min(cap, encryptedCap)
        }

        let id = UUID()
        publish(key, url: attachment.url, state: .loading(fraction: 0))
        let task = Task {
            await self.performDownload(attachment, httpsURL: httpsURL, key: key, id: id, automatic: automatic, sender: sender, maximumByteCount: cap)
        }
        downloads[key] = Download(id: id, url: attachment.url, automatic: automatic, task: task)
        return task
    }

    private func performDownload(
        _ attachment: TackyAttachment,
        httpsURL: URL,
        key: Key,
        id: UUID,
        automatic: Bool,
        sender: String?,
        maximumByteCount: Int64
    ) async {
        let url = attachment.url
        var temporaryURLs: [URL] = []
        defer {
            for temporary in temporaryURLs {
                Task { await store.removeTemporary(temporary) }
            }
        }
        let outcome: AttachmentState
        do {
            let downloadURL = try await store.temporaryURL(account: key.account)
            temporaryURLs.append(downloadURL)
            try await http.download(
                from: httpsURL,
                to: downloadURL,
                maximumByteCount: maximumByteCount,
                account: key.account,
                automatic: automatic,
                sender: sender,
                isSticker: attachment.isSticker
            ) { [weak self] fraction in
                Task { await self?.downloadProgressed(key, id: id, url: url, fraction: fraction) }
            }
            try Task.checkCancellation()

            var plainURL = downloadURL
            if let parsed = AttachmentCipher.parse(url) {
                let plaintextURL = try await store.temporaryURL(account: key.account)
                temporaryURLs.append(plaintextURL)
                try await Self.decrypt(fileAt: downloadURL, to: plaintextURL, secret: parsed.secret)
                plainURL = plaintextURL
            }
            try Task.checkCancellation()

            let mediaType = AttachmentMediaInspector.mediaType(
                forFileAt: plainURL,
                // Only the share's own: one guessed from the kind would beat the bytes.
                declared: attachment.mime,
                name: AttachmentNaming.displayName(for: attachment)
            )
            let name = AttachmentNaming.displayName(for: attachment, mediaType: mediaType)
            let fileURL = try await store.install(
                fileAt: plainURL,
                key: key.storeKey,
                account: key.account,
                url: url,
                name: AttachmentNaming.name(name, mediaType: mediaType),
                mediaType: mediaType
            )
            let previewURL = await installPreview(fileURL: fileURL, mediaType: mediaType, key: key)
            outcome = .loaded(fileURL: fileURL, previewURL: previewURL)
            logger.log("[attachment]", .debug, "downloaded", ["account": key.account.rawValue, "bytes": String(attachment.size)])
        } catch is CancellationError {
            outcome = .notLoaded
        } catch AttachmentHTTPError.cancelled {
            outcome = .notLoaded
        } catch AttachmentHTTPError.tooLarge where automatic {
            // The cap is a policy, not a failure: the row waits for a tap.
            outcome = .notLoaded
        } catch AttachmentHTTPError.refused where automatic {
            // So is the backend keeping an automatic fetch (or its redirect)
            // to the account's domain.
            outcome = .notLoaded
        } catch {
            logger.log("[attachment]", .warn, "download failed", ["account": key.account.rawValue], ("error", error))
            outcome = .failed(Self.message(of: error))
        }
        guard downloads[key]?.id == id else { return }
        downloads.removeValue(forKey: key)
        publish(key, url: url, state: outcome)
    }

    private func downloadProgressed(_ key: Key, id: UUID, url: String, fraction: Double) {
        guard downloads[key]?.id == id else { return }
        if case .loading(let previous) = states[key], abs(previous - fraction) < 0.02, fraction < 1 { return }
        publish(key, url: url, state: .loading(fraction: fraction))
    }

    private func installPreview(fileURL: URL, mediaType: String, key: Key) async -> URL? {
        guard let preview = await AttachmentMediaInspector.preview(forFileAt: fileURL, mediaType: mediaType) else { return nil }
        return try? await store.installPreview(preview, key: key.storeKey, account: key.account)
    }

    private nonisolated static func decrypt(fileAt sourceURL: URL, to destinationURL: URL, secret: AttachmentShareSecret) async throws {
        let ciphertext = try Data(contentsOf: sourceURL, options: .mappedIfSafe)
        let plaintext = try AttachmentCipher.open(ciphertext, secret: secret)
        try plaintext.write(to: destinationURL, options: .atomic)
    }

    private nonisolated static func encrypt(fileAt sourceURL: URL, to destinationURL: URL, secret: AttachmentShareSecret) async throws {
        let plaintext = try Data(contentsOf: sourceURL, options: .mappedIfSafe)
        let ciphertext = try AttachmentCipher.seal(plaintext, secret: secret)
        try ciphertext.write(to: destinationURL, options: .atomic)
    }

    // MARK: - Uploading

    /// Ask for a slot, encrypt if the chat says so, PUT, and hand the URL to
    /// the backend to send (`message send_file`, the picked caption attached
    /// to it). Returns once the share is sent; throws with the upload kept as
    /// a failed `PendingUpload` the chat can retry or dismiss.
    func send(_ picked: PickedAttachment, account: BareJID, chat: String) async throws {
        guard !suspendedAccounts.contains(account) else { throw XMPPError.offline }
        let key = UploadKey(account: account, id: picked.id)
        guard register(picked, caption: picked.caption, key: key, chat: chat) else { return }
        await sendFile(try await runUpload(key), caption: picked.caption, account: account, chat: chat)
        finishUpload(key, removeFile: true)
    }

    /// Several pictures and clips as one album (`message send_album`), the
    /// caption with them. Each is uploaded first, one at a time; what
    /// uploaded goes out (one file as a plain share) with the caption, and
    /// a failed one stays a `PendingUpload` whose retry sends it on its own
    /// (the first of them with the caption when nothing went). Throws the
    /// first failure after sending the rest.
    func sendAlbum(_ picked: [PickedAttachment], caption: String?, account: BareJID, chat: String) async throws {
        guard !suspendedAccounts.contains(account) else { throw XMPPError.offline }
        let keys = picked.compactMap { item -> UploadKey? in
            let key = UploadKey(account: account, id: item.id)
            return register(item, caption: nil, key: key, chat: chat) ? key : nil
        }
        var sent: [Uploaded] = []
        var sentKeys: [UploadKey] = []
        var failure: (any Error)?
        for key in keys {
            do {
                sent.append(try await runUpload(key))
                sentKeys.append(key)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                failure = failure ?? error
            }
        }
        if sent.isEmpty {
            // Nothing went: the caption goes with the first file retried.
            if let first = keys.first(where: { uploads[$0] != nil }) { uploads[first]?.caption = caption }
        } else if sent.count == 1 {
            await sendFile(sent[0], caption: caption, account: account, chat: chat)
        } else {
            await runtime.api.messageSendAlbum(
                account.rawValue, chat: chat, files: sent.map(Self.albumFile), caption: caption ?? ""
            )
        }
        for key in sentKeys { finishUpload(key, removeFile: true) }
        if let failure { throw failure }
    }

    /// A recorded voice note: `kind: "voice"` with its length. Recorded
    /// offline it stays a failed upload to retry, as one cut off mid-upload
    /// does: it cannot be recorded again. An empty file is deleted.
    func sendVoiceNote(fileURL: URL, durationMilliseconds: Int64, account: BareJID, chat: String) async throws {
        let picked: PickedAttachment
        do {
            picked = try PickedAttachment.file(fileURL, voiceDurationMilliseconds: max(0, durationMilliseconds), temporary: true)
        } catch {
            try? FileManager.default.removeItem(at: fileURL)
            throw error
        }
        let key = UploadKey(account: account, id: picked.id)
        if suspendedAccounts.contains(account), register(picked, caption: nil, key: key, chat: chat) {
            failUpload(key, error: XMPPError.offline)
        }
        try await send(picked, account: account, chat: chat)
    }

    /// Try a failed upload again with the same file.
    func retryUpload(id: String, account: BareJID) async throws {
        let key = UploadKey(account: account, id: id)
        guard let entry = uploads[key], entry.task == nil else { return }
        guard !suspendedAccounts.contains(account) else { throw XMPPError.offline }
        uploads[key]?.pending = PendingUpload(
            id: id, chat: entry.pending.chat, name: entry.pending.name, fraction: 0, error: nil, finished: false
        )
        publishUpload(key)
        await sendFile(try await runUpload(key), caption: entry.caption, account: account, chat: entry.pending.chat)
        finishUpload(key, removeFile: true)
    }

    /// Drop an upload: a failed one from the list, a running one is stopped.
    func dismissUpload(id: String, account: BareJID) async {
        let key = UploadKey(account: account, id: id)
        guard let entry = uploads[key] else { return }
        if let task = entry.task {
            task.cancel()
            _ = try? await task.value
        }
        finishUpload(key, removeFile: true)
    }

    func pendingUploads(account: BareJID, chat: String) async -> [PendingUpload] {
        uploads
            .filter { $0.key.account == account && $0.value.pending.chat == chat }
            .values
            .sorted { $0.createdAt < $1.createdAt }
            .map(\.pending)
    }

    /// Lists a new upload; false when one with its id is already listed.
    private func register(_ picked: PickedAttachment, caption: String?, key: UploadKey, chat: String) -> Bool {
        guard uploads[key] == nil else { return false }
        uploads[key] = Upload(
            pending: PendingUpload(id: picked.id, chat: chat, name: picked.name, fraction: 0, error: nil, finished: false),
            picked: picked,
            caption: caption,
            createdAt: Date(),
            task: nil
        )
        publishUpload(key)
        return true
    }

    private func sendFile(_ file: Uploaded, caption: String?, account: BareJID, chat: String) async {
        let picked = file.picked
        await runtime.api.messageSendFile(
            account.rawValue,
            chat: chat,
            url: file.url,
            name: picked.name,
            size: picked.size,
            mime: picked.mime,
            thumb: file.thumb?.dataURI ?? "",
            thumbWidth: file.thumb?.width ?? 0,
            thumbHeight: file.thumb?.height ?? 0,
            kind: picked.isVoiceNote ? "voice" : nil,
            durationMilliseconds: picked.voiceDurationMilliseconds ?? 0,
            hash: file.hash,
            caption: caption ?? ""
        )
        logger.log("[attachment]", .debug, "sent", ["account": account.rawValue, "bytes": String(picked.size), "hashed": file.hash == nil ? "0" : "1"])
    }

    private static func albumFile(_ file: Uploaded) -> TackyTypes.AlbumFile {
        TackyTypes.AlbumFile(
            hash: file.hash,
            mime: file.picked.mime,
            name: file.picked.name,
            size: .number(Double(file.picked.size)),
            thumb: file.thumb?.dataURI,
            thumbHeight: file.thumb?.height,
            thumbWidth: file.thumb?.width,
            url: file.url
        )
    }

    /// Uploads; the caller sends the file, then finishes the upload.
    private func runUpload(_ key: UploadKey) async throws -> Uploaded {
        let task = Task { try await self.performUpload(key) }
        uploads[key]?.task = task
        do {
            return try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
        } catch {
            failUpload(key, error: error)
            throw error
        }
    }

    /// The upload stays listed with the reason and a retry.
    private func failUpload(_ key: UploadKey, error: any Error) {
        guard let pending = uploads[key]?.pending else { return }
        uploads[key]?.task = nil
        uploads[key]?.pending = PendingUpload(
            id: pending.id, chat: pending.chat, name: pending.name, fraction: pending.fraction, error: Self.message(of: error), finished: false
        )
        publishUpload(key)
        logger.log("[attachment]", .warn, "upload failed", ["account": key.account.rawValue], ("error", error))
    }

    private func performUpload(_ key: UploadKey) async throws -> Uploaded {
        guard let entry = uploads[key] else { throw XMPPError.cancelled }
        let picked = entry.picked
        let acc = key.account.rawValue
        let chat = entry.pending.chat
        let api = runtime.api

        // The slot's name lands in the storage URL and the server's logs:
        // a fresh one with only the extension kept; the share says the real one.
        let fileExtension = (picked.name as NSString).pathExtension
        let slotName = UUID().uuidString + (fileExtension.isEmpty ? "" : "." + fileExtension)
        let slot = try await api.messageUploadSlot(acc, chat: chat, name: slotName, size: picked.size, mime: picked.mime)
        guard
            let putURL = Self.secureURL(slot.putURL),
            Self.secureURL(slot.getURL) != nil
        else {
            throw AttachmentHTTPError.invalidResponse
        }
        try Task.checkCancellation()

        var temporaryURLs: [URL] = []
        defer {
            for temporary in temporaryURLs {
                Task { await store.removeTemporary(temporary) }
            }
        }

        // The plaintext as a file: the PUT streams from disk.
        let plainURL: URL
        switch picked.source {
        case .file(let url):
            plainURL = url

        case .data(let data):
            let url = try await store.temporaryURL(account: key.account)
            temporaryURLs.append(url)
            try data.write(to: url, options: .atomic)
            plainURL = url
        }

        var uploadURL = plainURL
        var shareURL = slot.getURL
        var contentType = picked.mime
        var uploadByteCount = picked.size
        if slot.encrypt {
            let secret = try AttachmentCipher.makeSecret()
            let ciphertextURL = try await store.temporaryURL(account: key.account)
            temporaryURLs.append(ciphertextURL)
            try await Self.encrypt(fileAt: plainURL, to: ciphertextURL, secret: secret)
            uploadURL = ciphertextURL
            shareURL = AttachmentCipher.shareURL(getURL: slot.getURL, secret: secret)
            // XEP-0454: what goes up is opaque, and saying so keeps a server
            // from trying to serve ciphertext as an image.
            contentType = "application/octet-stream"
            uploadByteCount = picked.size + Int64(AttachmentShareSecret.tagByteCount)
        }
        if slot.maxFileSize > 0, uploadByteCount > slot.maxFileSize {
            throw AttachmentHTTPError.tooLarge
        }
        try Task.checkCancellation()

        // The XEP-0264 thumbnail, and only when the share goes out in the
        // clear: for an encrypted one the backend emits no SIMS at all, and a
        // thumbnail in the clear is a preview of the picture the reader asked
        // us to encrypt (the JS client's rule).
        let thumb = slot.encrypt ? nil : await AttachmentMediaInspector.wireThumbnail(forFileAt: plainURL, mediaType: picked.mime)
        // XEP-0300 in the share's metadata: anotherim-desktop shows no share,
        // and tacky sends no album, without it. An encrypted one goes without.
        let hash = slot.encrypt ? nil : try await Self.sha256(fileAt: plainURL)

        try await http.upload(
            fileURL: uploadURL,
            to: putURL,
            headers: slot.headers,
            contentType: contentType,
            account: key.account
        ) { [weak self] fraction in
            Task { await self?.uploadProgressed(key, fraction: fraction) }
        }
        try Task.checkCancellation()

        // Keep our own copy, so the bubble is loaded the moment the row arrives.
        await keepSentCopy(plainURL: plainURL, picked: picked, shareURL: shareURL, account: key.account)
        return Uploaded(picked: picked, url: shareURL, thumb: thumb, hash: hash)
    }

    private func keepSentCopy(plainURL: URL, picked: PickedAttachment, shareURL: String, account: BareJID) async {
        do {
            let storeKey = AttachmentStore.key(for: shareURL)
            let staged = try await store.temporaryURL(account: account)
            try FileManager.default.copyItem(at: plainURL, to: staged)
            let fileURL = try await store.install(
                fileAt: staged, key: storeKey, account: account, url: shareURL, name: picked.name, mediaType: picked.mime
            )
            let key = Key(account: account, storeKey: storeKey)
            let previewURL = await installPreview(fileURL: fileURL, mediaType: picked.mime, key: key)
            publish(key, url: shareURL, state: .loaded(fileURL: fileURL, previewURL: previewURL))
        } catch {
            logger.log("[attachment]", .warn, "could not keep the sent copy", nil, ("error", error))
        }
    }

    private func uploadProgressed(_ key: UploadKey, fraction: Double) {
        guard let entry = uploads[key], entry.task != nil else { return }
        if abs(entry.pending.fraction - fraction) < 0.02, fraction < 1 { return }
        uploads[key]?.pending = PendingUpload(
            id: entry.pending.id, chat: entry.pending.chat, name: entry.pending.name,
            fraction: fraction, error: nil, finished: false
        )
        publishUpload(key)
    }

    private func finishUpload(_ key: UploadKey, removeFile: Bool) {
        guard let entry = uploads.removeValue(forKey: key) else { return }
        if removeFile, entry.picked.temporary, let fileURL = entry.picked.fileURL {
            try? FileManager.default.removeItem(at: fileURL)
        }
        let pending = PendingUpload(
            id: entry.pending.id, chat: entry.pending.chat, name: entry.pending.name,
            fraction: entry.pending.fraction, error: entry.pending.error, finished: true
        )
        yield(AttachmentEvent(account: key.account, upload: pending))
    }

    // MARK: - Internals

    private var automaticMaximumByteCount: Int64 {
        switch network {
        case .wifi: policy.wifiMaximumByteCount
        case .cellular: policy.cellularMaximumByteCount
        }
    }

    private func restricts(from previous: Int64) -> Bool {
        !policy.enabled || automaticMaximumByteCount < previous
    }

    private func cancelAutomaticDownloads() async {
        let entries = downloads.filter { $0.value.automatic }
        for (key, download) in entries {
            downloads.removeValue(forKey: key)
            download.task.cancel()
        }
        for (key, download) in entries {
            _ = await download.task.value
            publish(key, url: download.url, state: .notLoaded)
        }
    }

    private func cancelTransfers(for account: BareJID, dropUploads: Bool) async {
        let entries = downloads.filter { $0.key.account == account }
        for (key, download) in entries {
            downloads.removeValue(forKey: key)
            download.task.cancel()
        }
        for (key, download) in entries {
            _ = await download.task.value
            publish(key, url: download.url, state: .notLoaded)
        }
        let uploadKeys = uploads.keys.filter { $0.account == account }
        for key in uploadKeys {
            if let task = uploads[key]?.task {
                task.cancel()
                _ = try? await task.value
            }
            if dropUploads {
                finishUpload(key, removeFile: true)
            }
        }
    }

    private func publish(_ key: Key, url: String, state: AttachmentState) {
        if case .notLoaded = state {
            states.removeValue(forKey: key)
        } else {
            states[key] = state
        }
        yield(AttachmentEvent(account: key.account, url: url, state: state))
    }

    private func publishUpload(_ key: UploadKey) {
        guard let entry = uploads[key] else { return }
        yield(AttachmentEvent(account: key.account, upload: entry.pending))
    }

    private func yield(_ event: AttachmentEvent) {
        for continuation in subscribers.values {
            continuation.yield(event)
        }
    }

    private static func secureURL(_ value: String) -> URL? {
        guard
            let url = URL(string: value),
            url.scheme?.lowercased() == "https",
            url.host?.isEmpty == false,
            url.user == nil,
            url.password == nil,
            url.fragment == nil
        else {
            return nil
        }
        return url
    }

    private static func message(of error: any Error) -> String {
        if let error = error as? AttachmentHTTPError { return error.localizedDescription }
        if let error = error as? AttachmentCipher.CipherError { return error.localizedDescription }
        if let error = error as? XMPPError { return error.message }
        if let error = error as? TackyError { return XMPPError.from(error).message }
        return error.localizedDescription
    }
}
