// swiftlint:disable file_length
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
    /// What a tapped file may be beyond the size its message declares.
    static let declaredSizeMargin: Int64 = 1024 * 1024
    /// The most a tapped file of no declared size may be.
    static let undeclaredSizeLimit: Int64 = 1024 * 1024 * 1024

    /// The cap of a download the reader asked for.
    static func requestedByteLimit(declaredSize: Int64) -> Int64 {
        declaredSize > 0 ? declaredSize + declaredSizeMargin : undeclaredSizeLimit
    }

    private struct Key: Hashable, Sendable {
        let account: BareJID
        let storeKey: String
    }

    private struct Download {
        let id: UUID
        let url: String
        let automatic: Bool
        let task: Task<Void, Never>
        let wanted: Wanted
    }

    /// A fetch as it was asked for, to ask again.
    private struct Wanted {
        let attachment: TackyAttachment
        let automatic: Bool
        let sender: String?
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
    /// The phone is locked: the cache is closed, nothing can land in it.
    private var deviceLocked = false
    /// Fetches the lock kept from starting or from landing, begun again on unlock.
    private var waiting: [Key: Wanted] = [:]
    private var protectionRaised = false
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
        await raiseProtectionIfNeeded()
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
        await startWaiting()
    }

    /// The phone locks or unlocks (data protection). Locked, the cache's files can be neither read nor written:
    /// a download in flight goes on outside the cache and lands in it on unlock, and whatever is asked for
    /// meanwhile begins then. Uploads go on, their copies are outside the cache too.
    func setDeviceLocked(_ locked: Bool) async {
        guard deviceLocked != locked else { return }
        deviceLocked = locked
        guard !locked else { return }
        await raiseProtectionIfNeeded()
        await startWaiting()
    }

    /// whether the phone is locked as last told (`setDeviceLocked`)
    var isDeviceLocked: Bool { deviceLocked }

    private func untilUnlocked() async throws {
        while deviceLocked {
            try await Task.sleep(for: .milliseconds(200))
        }
    }

    private func raiseProtectionIfNeeded() async {
        guard !protectionRaised, !deviceLocked else { return }
        protectionRaised = await store.raiseProtection()
    }

    private func startWaiting() async {
        guard !deviceLocked else { return }
        for (key, wanted) in waiting where !suspendedAccounts.contains(key.account) {
            waiting.removeValue(forKey: key)
            _ = await startFetch(wanted.attachment, account: key.account, automatic: wanted.automatic, sender: wanted.sender)
        }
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
        waiting = waiting.filter { $0.key.account != account }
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
                defaultValue: "This file was encrypted in a way this app cannot open"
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
        guard !attachments.isEmpty, admits(message, isContact: isContact) else { return }
        let sender = Self.sender(of: message, account: account, chat: chat)
        for attachment in attachments {
            _ = await startFetch(attachment, account: account, automatic: true, sender: sender)
        }
    }

    /// One file of a message the reader did not ask for (the next voice note) under the same rule, awaited.
    func autoFetch(_ attachment: TackyAttachment, of message: TackyMessage, account: BareJID, chat: BareJID, isContact: Bool) async {
        guard admits(message, isContact: isContact) else { return }
        let sender = Self.sender(of: message, account: account, chat: chat)
        guard let task = await startFetch(attachment, account: account, automatic: true, sender: sender) else { return }
        await task.value
    }

    /// A picture beside the one open in the viewer, awaited: under the bubbles' rule, else the download in flight
    /// for it, if any.
    func fetchNeighbour(_ attachment: TackyAttachment, of message: TackyMessage, account: BareJID, chat: BareJID, isContact: Bool) async {
        await autoFetch(attachment, of: message, account: account, chat: chat, isContact: isContact)
        let key = Key(account: account, storeKey: AttachmentStore.key(for: attachment.url))
        await downloads[key]?.task.value
    }

    private func admits(_ message: TackyMessage, isContact: Bool) -> Bool {
        message.isOutgoing || (policy.enabled && isContact)
    }

    func cancel(_ attachment: TackyAttachment, account: BareJID) async {
        let key = Key(account: account, storeKey: AttachmentStore.key(for: attachment.url))
        waiting.removeValue(forKey: key)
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
        let wanted = Wanted(attachment: attachment, automatic: automatic, sender: sender)
        guard !deviceLocked else {
            waiting[key] = wanted
            return nil
        }

        var cap = Self.requestedByteLimit(declaredSize: attachment.size)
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
        downloads[key] = Download(id: id, url: attachment.url, automatic: automatic, task: task, wanted: wanted)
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
            let downloadURL = try await store.outgoingURL(account: key.account)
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
            try await untilUnlocked()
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
        } catch _ where deviceLocked {
            // the lock closed the cache under it: no failure, it begins again on unlock
            waiting[key] = downloads[key]?.wanted
            outcome = .notLoaded
        } catch {
            logger.log("[attachment]", .warn, "download failed", ["account": key.account.rawValue], error: error)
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

    // MARK: - Uploading

    /// Ask for a slot, encrypt if the chat says so, PUT, and hand the URL to
    /// the backend to send (`message send_file`, the picked caption attached
    /// to it); a file staged from the tray sends what went up, waiting while
    /// it goes. Returns once the share is sent; throws with the upload kept
    /// as a failed `PendingUpload` the chat can retry or dismiss. False when
    /// the file is listed already and nothing was sent here.
    @discardableResult
    func send(
        _ picked: PickedAttachment, replyTo: String? = nil, options: ChatSendOptions = ChatSendOptions(), account: BareJID, chat: String
    ) async throws -> Bool {
        let key = UploadKey(account: account, id: picked.id)
        guard adopt(picked, caption: picked.caption, replyTo: replyTo, options: options, key: key, chat: chat) else {
            // Listed already: a voice note recorded offline, kept for its retry.
            if suspendedAccounts.contains(account) { throw XMPPError.offline }
            return false
        }
        try await sendFile(try await uploaded(key), caption: picked.caption, replyTo: replyTo, options: options, account: account, chat: chat)
        finishUpload(key, removeFile: true)
        return true
    }

    /// Several files as one album (`message send_album`), the
    /// caption with them. Each is uploaded first, one at a time, unless the
    /// tray staged it already; what uploaded goes out (one file as a plain
    /// share) with the caption, and a failed one stays a `PendingUpload`
    /// whose retry sends it on its own (the first of them with the caption
    /// when nothing went). Throws the first failure after sending the rest.
    /// As spoilers the files go one by one, the caption with the last: an album is hidden by nothing
    /// (`send_album` takes no spoiler), a file's message with its caption is. With an app among them too: it needs a
    /// thread of its own.
    func sendAlbum(
        _ picked: [PickedAttachment], caption: String?, replyTo: String? = nil, options: ChatSendOptions = ChatSendOptions(), account: BareJID,
        chat: String
    ) async throws {
        let keys = picked.compactMap { item -> UploadKey? in
            let key = UploadKey(account: account, id: item.id)
            return adopt(item, caption: nil, options: options, key: key, chat: chat) ? key : nil
        }
        var sent: [Uploaded] = []
        var sentKeys: [UploadKey] = []
        var failure: (any Error)?
        for key in keys {
            do {
                sent.append(try await uploaded(key))
                sentKeys.append(key)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                failure = failure ?? error
            }
        }
        if sent.isEmpty {
            // Nothing went: the caption goes with the first file retried.
            if let first = keys.first(where: { uploads[$0] != nil }) {
                uploads[first]?.caption = caption
                uploads[first]?.replyTo = replyTo
            }
        } else if sent.count == 1 || options.spoiler != nil || sent.contains(where: \.picked.isWebxdc) {
            for (index, file) in sent.enumerated() {
                try await sendFile(
                    file, caption: index == sent.count - 1 ? caption : nil, replyTo: index == 0 ? replyTo : nil, options: options,
                    account: account, chat: chat
                )
            }
        } else {
            await runtime.api.messageSendAlbum(
                account.rawValue, chat: chat, files: sent.map(Self.albumFile), caption: caption ?? "", replyToID: replyTo, silent: options.silent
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

    /// Try a failed upload again with the same file; false when there is none to try.
    @discardableResult
    func retryUpload(id: String, account: BareJID) async throws -> Bool {
        let key = UploadKey(account: account, id: id)
        guard let entry = uploads[key], entry.task == nil else { return false }
        guard !suspendedAccounts.contains(account) else { throw XMPPError.offline }
        restartUpload(key)
        try await sendFile(
            try await runUpload(key), caption: entry.caption, replyTo: entry.replyTo, options: entry.options, account: account,
            chat: entry.pending.chat
        )
        finishUpload(key, removeFile: true)
        return true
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

    /// A file put in a composer's tray goes up at once (the user,
    /// 2026-11-12) while the chat's file goes up encrypted (anotherim-js
    /// staging.ts, its issue #259): the slot, the cipher and the PUT as Send
    /// runs them, its progress to `report` and no message made; `send` or
    /// `sendAlbum` takes it over later. Again for a failed one, it runs
    /// again. False when it waits for Send instead, nothing put up: a chat
    /// in the clear, whose file is not on the server until it is sent.
    @discardableResult
    func stage(_ picked: PickedAttachment, account: BareJID, chat: String, report: @escaping @Sendable (PendingUpload) -> Void) async -> Bool {
        let key = UploadKey(account: account, id: picked.id)
        if let entry = uploads[key] {
            // Running, done, or Send's already: nothing to start.
            guard entry.report != nil, entry.task == nil else { return true }
        } else {
            _ = register(picked, caption: nil, key: key, chat: chat, report: report, publish: false)
        }
        guard await uploadsEncrypted(account: account, chat: chat) else { return waitForSend(key) }
        // removed from the tray or taken by send while asked
        guard uploads[key]?.report != nil, uploads[key]?.task == nil else { return true }
        restartUpload(key)
        guard !suspendedAccounts.contains(account) else {
            failUpload(key, error: XMPPError.offline)
            return true
        }
        do {
            _ = try await runUpload(key, sealedOnly: true)
        } catch is ClearBeforeSend {
            return waitForSend(key)
        } catch {
            return true
        }
        // Up: told as the whole of it, whatever the PUT's last progress said.
        guard let pending = uploads[key]?.pending else { return true }
        uploads[key]?.pending = PendingUpload(id: pending.id, chat: pending.chat, name: pending.name, fraction: 1, error: nil, finished: false)
        publishUpload(key)
        return true
    }

    /// Forgotten without a word while the tray has it: Send uploads it.
    private func waitForSend(_ key: UploadKey) -> Bool {
        if uploads[key]?.report != nil {
            uploads.removeValue(forKey: key)
        }
        return false
    }

    /// `message upload_encrypt`; no answer is a no.
    private func uploadsEncrypted(account: BareJID, chat: String) async -> Bool {
        (try? await runtime.api.messageUploadEncrypt(account.rawValue, chat: chat)) ?? false
    }

    /// The tray's cross: the staged upload stopped and forgotten, with our
    /// copy of what went up (the server's stays: XEP-0363 has no delete).
    func unstage(id: String, account: BareJID) async {
        let key = UploadKey(account: account, id: id)
        guard let entry = uploads[key], entry.report != nil else { return }
        entry.task?.cancel()
        if let done = try? await entry.task?.value {
            await store.remove(key: AttachmentStore.key(for: done.url), account: account)
        }
        finishUpload(key, removeFile: false)
    }

    func pendingUploads(account: BareJID, chat: String) async -> [PendingUpload] {
        uploads
            .filter { $0.key.account == account && $0.value.pending.chat == chat && $0.value.report == nil }
            .values
            .sorted { $0.createdAt < $1.createdAt }
            .map(\.pending)
    }

    /// Lists a new upload; false when one with its id is already listed.
    private func register(
        _ picked: PickedAttachment, caption: String?, replyTo: String? = nil, options: ChatSendOptions = ChatSendOptions(), key: UploadKey,
        chat: String, report: (@Sendable (PendingUpload) -> Void)? = nil, publish: Bool = true
    ) -> Bool {
        guard uploads[key] == nil else { return false }
        uploads[key] = Upload(
            pending: PendingUpload(id: picked.id, chat: chat, name: picked.name, fraction: 0, error: nil, finished: false),
            picked: picked,
            caption: caption,
            replyTo: replyTo,
            options: options,
            createdAt: Date(),
            task: nil,
            report: report
        )
        if publish {
            publishUpload(key)
        }
        return true
    }

    /// Send's hold on a file: one the tray staged is taken over (listed in
    /// the chat from now, its file the service's to delete), any other
    /// listed anew; false for one Send has already.
    private func adopt(
        _ picked: PickedAttachment, caption: String?, replyTo: String? = nil, options: ChatSendOptions = ChatSendOptions(), key: UploadKey,
        chat: String
    ) -> Bool {
        guard uploads[key]?.report != nil else {
            return register(picked, caption: caption, replyTo: replyTo, options: options, key: key, chat: chat)
        }
        uploads[key]?.report = nil
        uploads[key]?.caption = caption
        uploads[key]?.replyTo = replyTo
        uploads[key]?.options = options
        publishUpload(key)
        return true
    }

    /// What went up for the file: a staged upload's, waited for while it
    /// runs (its failure is listed by the `runUpload` staging awaits), else
    /// a fresh upload (a staged one that failed runs again: Send asks). A
    /// staged url goes only while the chat still encrypts as it went up
    /// (`upload_encrypt`, asked now): else it goes up again, the old url
    /// never sent.
    private func uploaded(_ key: UploadKey) async throws -> Uploaded {
        if let task = uploads[key]?.task, let chat = uploads[key]?.pending.chat {
            do {
                let file = try await task.value
                if await uploadsEncrypted(account: key.account, chat: chat) == file.encrypted { return file }
                await store.remove(key: AttachmentStore.key(for: file.url), account: key.account)
            } catch is ClearBeforeSend {}
        }
        guard !suspendedAccounts.contains(key.account) else {
            failUpload(key, error: XMPPError.offline)
            throw XMPPError.offline
        }
        restartUpload(key)
        return try await runUpload(key)
    }

    /// Back to nothing sent, before the upload runs again.
    private func restartUpload(_ key: UploadKey) {
        guard let pending = uploads[key]?.pending else { return }
        uploads[key]?.pending = PendingUpload(id: pending.id, chat: pending.chat, name: pending.name, fraction: 0, error: nil, finished: false)
        publishUpload(key)
    }

    private func sendFile(
        _ file: Uploaded, caption: String?, replyTo: String? = nil, options: ChatSendOptions = ChatSendOptions(), account: BareJID, chat: String
    ) async throws {
        let picked = file.picked
        guard picked.wordsSealed != nil else {
            return try await share(file, caption: caption, replyTo: replyTo, options: options, account: account, chat: chat)
        }
        // a message's words: their row goes after, so libtacky has to have the file; a refusal leaves it listed
        do {
            if picked.wordsSealed == true, !(await uploadsEncrypted(account: account, chat: chat)) { throw Self.wordsUnsealed }
            try await share(file, caption: caption, replyTo: replyTo, options: options, account: account, chat: chat)
        } catch {
            failUpload(UploadKey(account: account, id: picked.id), error: error)
            throw error
        }
    }

    /// the words were encrypted and the chat no longer is
    static var wordsUnsealed: XMPPError {
        XMPPError(.unsupported, String(localized: "Chat.message.asFile.unsealed", defaultValue: "Not sent: the message was encrypted, this chat no longer is"))
    }

    private func share(
        _ file: Uploaded, caption: String?, replyTo: String?, options: ChatSendOptions, account: BareJID, chat: String
    ) async throws {
        let picked = file.picked
        try await runtime.api.messageSendFile(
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
            caption: caption ?? "",
            replyToID: replyTo,
            // an app's instance is the thread its file starts, as libtacky's own `send_app` does
            thread: picked.isWebxdc ? UUID().uuidString.lowercased() : nil,
            options: options,
            confirmed: picked.wordsSealed != nil
        )
        logger.log("[attachment]", .debug, "sent", ["account": account.rawValue, "bytes": String(picked.size), "hashed": file.hash == nil ? "0" : "1"])
    }

    /// Uploads; the caller sends the file, then finishes the upload. `sealedOnly`: into a slot that encrypts, or
    /// nothing put up (`ClearBeforeSend`).
    private func runUpload(_ key: UploadKey, sealedOnly: Bool = false) async throws -> Uploaded {
        let task = Task { try await self.performUpload(key, sealedOnly: sealedOnly) }
        uploads[key]?.task = task
        do {
            return try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
        } catch {
            if !(error is ClearBeforeSend) {
                failUpload(key, error: error)
            }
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
        logger.log("[attachment]", .warn, "upload failed", ["account": key.account.rawValue], error: error)
    }

    private func performUpload(_ key: UploadKey, sealedOnly: Bool) async throws -> Uploaded {
        guard let entry = uploads[key] else { throw XMPPError.cancelled }
        let acc = key.account.rawValue
        let chat = entry.pending.chat
        let api = runtime.api

        var temporaryURLs: [URL] = []
        defer {
            for temporary in temporaryURLs {
                Task { await store.removeTemporary(temporary) }
            }
        }

        // The plaintext as a file: the PUT streams from disk.
        let pickedURL: URL
        switch entry.picked.source {
        case .file(let url):
            pickedURL = url

        case .data(let data):
            let url = try await store.outgoingURL(account: key.account)
            temporaryURLs.append(url)
            try data.write(to: url, options: .atomic)
            pickedURL = url
        }
        // A picture goes without where it was taken, in a copy of its own.
        let scratchURL = try await store.outgoingURL(account: key.account)
        temporaryURLs.append(scratchURL)
        let (picked, plainURL) = try Self.withoutLocation(entry.picked, at: pickedURL, scratchURL: scratchURL)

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
        // the chat went clear since it was asked: the file waits for send
        if sealedOnly, !slot.encrypt { throw ClearBeforeSend() }
        if entry.picked.wordsSealed == true, !slot.encrypt { throw Self.wordsUnsealed }
        try Task.checkCancellation()

        var uploadURL = plainURL
        var shareURL = slot.getURL
        var contentType = picked.mime
        var uploadByteCount = picked.size
        if slot.encrypt {
            let secret = try AttachmentCipher.makeSecret()
            let ciphertextURL = try await store.outgoingURL(account: key.account)
            temporaryURLs.append(ciphertextURL)
            try await Self.encrypt(fileAt: plainURL, to: ciphertextURL, secret: secret)
            uploadURL = ciphertextURL
            shareURL = AttachmentCipher.shareURL(getURL: slot.getURL, secret: secret)
            // XEP-0454: what goes up is opaque, and saying so keeps a server
            // from trying to serve ciphertext as an image.
            contentType = "application/octet-stream"
            uploadByteCount = picked.size + Int64(AttachmentShareSecret.tagByteCount)
        }
        // an encrypted file read under omemo 0.3 keeps its kind in the slot, and the put must match it
        if !slot.contentType.isEmpty {
            contentType = slot.contentType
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
            logger.log("[attachment]", .warn, "could not keep the sent copy", error: error)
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

    /// Off the list. A staged file is the tray's, never deleted here.
    private func finishUpload(_ key: UploadKey, removeFile: Bool) {
        guard let entry = uploads.removeValue(forKey: key) else { return }
        if removeFile, entry.report == nil, entry.picked.temporary, let fileURL = entry.picked.fileURL {
            try? FileManager.default.removeItem(at: fileURL)
        }
        let pending = PendingUpload(
            id: entry.pending.id, chat: entry.pending.chat, name: entry.pending.name,
            fraction: entry.pending.fraction, error: entry.pending.error, finished: true
        )
        if let report = entry.report { return report(pending) }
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
        if let report = entry.report { return report(entry.pending) }
        yield(AttachmentEvent(account: key.account, upload: entry.pending))
    }

    private func yield(_ event: AttachmentEvent) {
        for continuation in subscribers.values {
            continuation.yield(event)
        }
    }
}
