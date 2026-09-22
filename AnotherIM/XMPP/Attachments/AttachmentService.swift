import AnotherXMPPC
import Foundation
import UniformTypeIdentifiers

// swiftlint:disable file_length

struct AttachmentServiceEvent {
    let account: BareJID
    let attachmentID: String
    let state: AttachmentPresentationState
}

enum AttachmentSendPresentationPhase: Equatable {
    case queued
    case uploading
    case submitting
    case failed
}

struct AttachmentSendPresentation: Equatable, Identifiable {
    let localID: String
    let dialogJID: BareJID
    let createdAt: Date
    let attachments: [MessageAttachmentDraft]
    let phase: AttachmentSendPresentationPhase

    var id: String {
        localID
    }
}

enum AttachmentSendEvent {
    case changed(BareJID, AttachmentSendPresentation)
    case removed(BareJID, String)
}

enum AttachmentSendCancellation {
    case absent
    case completed
    case restored([MessageAttachmentDraft])
}

struct AttachmentAutomaticDownloadPolicy: Equatable {
    let enabled: Bool
    let wifiMaximumByteCount: Int64
    let cellularMaximumByteCount: Int64
}

enum AttachmentAutomaticDownloadNetwork: Equatable {
    case wifi
    case cellular
}

// swiftlint:disable:next type_body_length
actor AttachmentService {
    private static let openLimit: Int64 = 128 * 1024 * 1024
    private static let aesGCMTagByteCount: Int64 = 16
    private static let ciphertextMediaType = "application/octet-stream"

    private struct Key: Hashable {
        let account: BareJID
        let attachmentID: String
    }

    private struct ActiveDownload {
        let id: UUID
        let maximumByteCount: Int64
        let automatic: Bool
        let task: Task<AttachmentContent, Error>
    }

    private struct SendKey: Hashable {
        let account: BareJID
        let localID: String
    }

    private struct ActiveSend {
        enum Phase: Equatable {
            case uploading
            case submitting
        }

        let id: UUID
        let task: Task<[MessageAttachmentDraft], Error>
        var phase: Phase
    }

    private let runtime: XMPPRuntime
    private let logger: AppLogger
    private let store: AttachmentStore
    private let http = AttachmentHTTPClient()
    private var eventTask: Task<Void, Never>?
    private var states: [Key: AttachmentPresentationState] = [:]
    private var activeDownloads: [Key: ActiveDownload] = [:]
    private let contentResolutions = AttachmentTaskCoalescer<Key, AttachmentContent>()
    private let previewResolutions = AttachmentTaskCoalescer<Key, Data>()
    private var activeStages: [BareJID: [UUID: Task<AttachmentCryptoMaterial, Error>]] = [:]
    private var activeUploads: [BareJID: [UUID: Task<Void, Error>]] = [:]
    private var activeInspections: [Key: UUID] = [:]
    private var automaticDownloadRequests = Set<Key>()
    private var automaticDownloadExclusions = Set<Key>()
    private var activeSends: [SendKey: ActiveSend] = [:]
    private var failedSends = Set<SendKey>()
    private var automaticDownloadPolicy: AttachmentAutomaticDownloadPolicy
    private var automaticDownloadNetwork: AttachmentAutomaticDownloadNetwork = .cellular
    private var accountGenerations: [BareJID: UInt64] = [:]
    private var initializedAccounts = Set<BareJID>()
    private var suspendedAccounts = Set<BareJID>()
    private var subscribers: [UUID: AsyncStream<AttachmentServiceEvent>.Continuation] = [:]
    private var sendSubscribers: [UUID: AsyncStream<AttachmentSendEvent>.Continuation] = [:]

    init(
        runtime: XMPPRuntime,
        logger: AppLogger,
        store: AttachmentStore,
        automaticDownloadPolicy: AttachmentAutomaticDownloadPolicy
    ) {
        self.runtime = runtime
        self.logger = logger
        self.store = store
        self.automaticDownloadPolicy = automaticDownloadPolicy
    }

    func setAutomaticDownloadPolicy(_ policy: AttachmentAutomaticDownloadPolicy) async {
        guard automaticDownloadPolicy != policy else { return }
        let previousLimit = automaticDownloadMaximumByteCount
        automaticDownloadPolicy = policy
        guard previousLimit != automaticDownloadMaximumByteCount else { return }
        automaticDownloadExclusions.removeAll()
        if restrictsAutomaticDownloads(from: previousLimit) {
            await cancelAutomaticDownloads()
        }
    }

    func setAutomaticDownloadNetwork(_ network: AttachmentAutomaticDownloadNetwork) async {
        guard automaticDownloadNetwork != network else { return }
        let previousLimit = automaticDownloadMaximumByteCount
        automaticDownloadNetwork = network
        guard previousLimit != automaticDownloadMaximumByteCount else { return }
        automaticDownloadExclusions.removeAll()
        if restrictsAutomaticDownloads(from: previousLimit) {
            await cancelAutomaticDownloads()
        }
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

    func events() -> AsyncStream<AttachmentServiceEvent> {
        let id = UUID()
        return AsyncStream { continuation in
            subscribers[id] = continuation
            continuation.onTermination = { [weak self] _ in
                Task {
                    await self?.removeSubscriber(id)
                }
            }
        }
    }

    func sendEvents() -> AsyncStream<AttachmentSendEvent> {
        let subscriberID = UUID()
        return AsyncStream { continuation in
            sendSubscribers[subscriberID] = continuation
            continuation.onTermination = { [weak self] _ in
                Task {
                    await self?.removeSendSubscriber(subscriberID)
                }
            }
        }
    }

    func pendingSends(
        account: BareJID,
        dialogJID: BareJID? = nil
    ) async throws -> [AttachmentSendPresentation] {
        let transactions = try await store.transactions(account: account)
        return transactions.compactMap { transaction in
            if let dialogJID, transaction.dialogJID != dialogJID.rawValue {
                return nil
            }
            guard let peer = try? BareJID(transaction.dialogJID) else { return nil }
            return sendPresentation(transaction, dialogJID: peer, account: account)
        }
    }

    func stageFile(
        _ sourceURL: URL,
        contentType: UTType?,
        account: BareJID
    ) async throws -> MessageAttachmentDraft {
        try requireActiveAccount(account)
        let accessed = sourceURL.startAccessingSecurityScopedResource()
        defer {
            if accessed {
                sourceURL.stopAccessingSecurityScopedResource()
            }
        }
        let values = try sourceURL.resourceValues(forKeys: [
            .contentTypeKey,
            .fileSizeKey,
            .isRegularFileKey,
            .isSymbolicLinkKey
        ])
        guard values.isRegularFile == true, values.isSymbolicLink != true else {
            throw CocoaError(.fileReadUnsupportedScheme)
        }
        let resolvedType = contentType
            ?? values.contentType
            ?? UTType(filenameExtension: sourceURL.pathExtension)
        let inspection = AttachmentMediaInspector.inspect(
            url: sourceURL,
            declared: resolvedType?.preferredMIMEType
        )
        return try await stage(
            source: .file(sourceURL, securityScoped: false),
            sourceName: sourceURL.lastPathComponent,
            inspection: inspection,
            account: account
        )
    }

    func stageData(
        _ data: Data,
        name: String,
        mediaType: String?,
        account: BareJID
    ) async throws -> MessageAttachmentDraft {
        try requireActiveAccount(account)
        let inspection = AttachmentMediaInspector.inspect(data: data, declared: mediaType)
        return try await stage(
            source: .data(data),
            sourceName: name,
            inspection: inspection,
            account: account
        )
    }

    func persistSend(
        body: String?,
        attachments: [MessageAttachmentDraft],
        localID: String,
        to dialogJID: BareJID,
        account: BareJID
    ) async throws {
        guard !attachments.isEmpty, attachments.count <= Int(AXC_ATTACHMENT_PUBLIC_MAX) else {
            throw XMPPError.from(code: AXC_STATUS_INVALID_ARGUMENT)
        }
        try requireActiveAccount(account)
        if let stored = try await store.transaction(localID: localID, account: account) {
            guard
                stored.matches(
                    account: account,
                    dialogJID: dialogJID,
                    attachments: attachments
                )
            else {
                throw XMPPError.from(code: AXC_STATUS_INVALID_ARGUMENT)
            }
            return
        }

        let transaction = AttachmentSendTransaction(
            localID: localID,
            account: account,
            dialogJID: dialogJID,
            body: body,
            attachments: attachments
        )
        try await store.saveTransaction(transaction, account: account)
        logger.log(
            "[attachment]",
            .debug,
            "send persisted",
            [
                "account": account.rawValue,
                "attachments": attachments.map(\.attachmentID).joined(separator: ","),
                "dialog": dialogJID.rawValue,
                "localID": localID,
                "phase": "queued"
            ],
            nil
        )
    }

    func send(
        body: String?,
        attachments: [MessageAttachmentDraft],
        localID: String,
        to dialogJID: BareJID,
        account: BareJID
    ) async throws -> [MessageAttachmentDraft] {
        try requireActiveAccount(account)
        let key = SendKey(account: account, localID: localID)
        if let active = activeSends[key] {
            return try await active.task.value
        }

        failedSends.remove(key)
        let sendID = UUID()
        let task = Task { [self] in
            try await executeSend(
                body: body,
                attachments: attachments,
                localID: localID,
                to: dialogJID,
                account: account
            )
        }
        activeSends[key] = ActiveSend(id: sendID, task: task, phase: .uploading)
        defer {
            if activeSends[key]?.id == sendID {
                activeSends.removeValue(forKey: key)
            }
        }

        do {
            let attachments = try await task.value
            failedSends.remove(key)
            publishSendRemoved(account: account, localID: localID)
            return attachments
        } catch is CancellationError {
            if activeSends[key]?.id == sendID {
                activeSends.removeValue(forKey: key)
            }
            failedSends.remove(key)
            await publishStoredSend(localID: localID, account: account)
            throw CancellationError()
        } catch {
            await publishStoredSend(localID: localID, account: account, phase: .failed)
            throw error
        }
    }

    func retrySend(localID: String, account: BareJID) async throws {
        guard
            let transaction = try await store.transaction(localID: localID, account: account),
            let dialogJID = try? BareJID(transaction.dialogJID)
        else {
            throw XMPPError.from(code: AXC_STATUS_NOT_FOUND)
        }
        _ = try await send(
            body: transaction.body,
            attachments: transaction.attachments,
            localID: localID,
            to: dialogJID,
            account: account
        )
    }

    func cancelSend(
        localID: String,
        account: BareJID
    ) async throws -> AttachmentSendCancellation {
        let key = SendKey(account: account, localID: localID)
        var completed = false
        if let active = activeSends[key] {
            if active.phase == .uploading {
                active.task.cancel()
            }
            if case .success = await active.task.result {
                completed = true
            }
            if activeSends[key]?.id == active.id {
                activeSends.removeValue(forKey: key)
            }
        }
        if completed {
            return .completed
        }

        guard let transaction = try await store.transaction(localID: localID, account: account) else {
            failedSends.remove(key)
            publishSendRemoved(account: account, localID: localID)
            return .absent
        }
        if
            transaction.phase == .submitting,
            try await runtime.messageExists(localID, account: account)
        {
            failedSends.remove(key)
            await store.removeTransaction(localID: localID, account: account)
            publishSendRemoved(account: account, localID: localID)
            return .completed
        }

        failedSends.remove(key)
        await store.removeTransaction(localID: localID, account: account)
        publishSendRemoved(account: account, localID: localID)
        return .restored(transaction.attachments)
    }

    func discardSend(
        localID: String?,
        attachments: [MessageAttachmentDraft],
        account: BareJID
    ) async {
        guard let localID else {
            await discard(attachments, account: account)
            return
        }
        do {
            switch try await cancelSend(localID: localID, account: account) {
            case .absent:
                await discard(attachments, account: account)

            case .completed:
                break

            case .restored(let restored):
                await discard(restored, account: account)
            }
        } catch {
            logger.log(
                "[attachment]",
                .error,
                "failed to discard attachment send",
                ["account": account.rawValue, "localID": localID],
                ("orig", error)
            )
        }
    }

    func discard(_ draft: MessageAttachmentDraft, account: BareJID) async {
        do {
            try await runtime.discardAttachment(draft.attachmentID, account: account)
            await store.discard(draft, account: account)
        } catch {
            logger.log(
                "[attachment]",
                .error,
                "failed to discard attachment",
                ["account": account.rawValue, "attachment": draft.attachmentID],
                ("orig", error)
            )
        }
    }

    func discard(_ drafts: [MessageAttachmentDraft], account: BareJID) async {
        for draft in drafts {
            await discard(draft, account: account)
        }
    }

    func resumeAccount(_ account: BareJID) async {
        suspendedAccounts.remove(account)
        _ = currentGeneration(for: account)
        guard initializedAccounts.insert(account).inserted else { return }
        do {
            try await store.pruneTemporaryFiles(account: account)
        } catch {
            logger.log(
                "[attachment]",
                .error,
                "failed to prune stale attachment files",
                ["account": account.rawValue],
                ("orig", error)
            )
        }
    }

    func suspendAccount(_ account: BareJID) async {
        suspendedAccounts.insert(account)
        accountGenerations[account, default: 0] &+= 1
        activeInspections = activeInspections.filter { $0.key.account != account }
        automaticDownloadRequests = automaticDownloadRequests.filter { $0.account != account }
        let keys = activeDownloads.keys.filter { $0.account == account }
        var downloadTasks: [Task<AttachmentContent, Error>] = []
        for key in keys {
            if let active = activeDownloads.removeValue(forKey: key) {
                active.task.cancel()
                downloadTasks.append(active.task)
            }
            guard let current = states[key], current.phase == .downloading else { continue }
            let state = AttachmentPresentationState(
                phase: .remote,
                name: current.name,
                mediaType: current.mediaType,
                byteCount: current.byteCount,
                thumbnailData: current.thumbnailData
            )
            states[key] = state
            publish(key, state: state)
        }
        await contentResolutions.cancel { $0.account == account }
        await previewResolutions.cancel { $0.account == account }
        for task in downloadTasks {
            _ = try? await task.value
        }
        if let uploads = activeUploads.removeValue(forKey: account) {
            for task in uploads.values {
                task.cancel()
            }
            for task in uploads.values {
                _ = try? await task.value
            }
        }
        if let stages = activeStages.removeValue(forKey: account) {
            for task in stages.values {
                task.cancel()
            }
            for task in stages.values {
                _ = try? await task.value
            }
        }
        let sends = activeSends.filter { $0.key.account == account }
        for active in sends.values {
            active.task.cancel()
        }
        for active in sends.values {
            _ = try? await active.task.value
        }
        activeSends = activeSends.filter { $0.key.account != account }
        failedSends = Set(failedSends.filter { $0.account != account })
    }

    func lock() async {
        let accounts = Set(accountGenerations.keys)
            .union(states.keys.map(\.account))
            .union(activeDownloads.keys.map(\.account))
            .union(activeStages.keys)
            .union(activeUploads.keys)
            .union(activeSends.keys.map(\.account))
        for account in accounts {
            await suspendAccount(account)
        }
        await contentResolutions.cancelAll()
        await previewResolutions.cancelAll()
        states.removeAll()
        activeInspections.removeAll()
        automaticDownloadRequests.removeAll()
        automaticDownloadExclusions.removeAll()
        initializedAccounts.removeAll()
    }

    func removeAccount(_ account: BareJID) async {
        await suspendAccount(account)
        states = states.filter { $0.key.account != account }
        activeInspections = activeInspections.filter { $0.key.account != account }
        automaticDownloadRequests = automaticDownloadRequests.filter { $0.account != account }
        automaticDownloadExclusions = automaticDownloadExclusions.filter {
            $0.account != account
        }
        initializedAccounts.remove(account)
        await store.removeAccount(account)
    }

    func presentation(for attachment: AttachmentSnapshot, account: BareJID) async -> AttachmentPresentationState {
        let key = Key(account: account, attachmentID: attachment.attachmentID)
        var state = states[key] ?? AttachmentPresentationState.remote(attachment)

        if state.thumbnailData == nil, !suspendedAccounts.contains(account) {
            var thumbnailData = try? await store.displayPreviewData(attachmentID: attachment.attachmentID, account: account)
            if thumbnailData == nil {
                thumbnailData = try? await resolvePreviewData(attachment, account: account)
            }
            if let thumbnailData {
                state = AttachmentPresentationState(
                    phase: state.phase,
                    name: state.name,
                    mediaType: state.mediaType,
                    byteCount: state.byteCount,
                    thumbnailData: thumbnailData
                )
            }
        }

        states[key] = state
        if state.phase != .available, state.phase != .downloading || activeDownloads[key] == nil {
            scheduleAvailabilityCheck(attachment, account: account, automatic: false)
        }
        return state
    }

    func content(
        for attachment: AttachmentSnapshot,
        account: BareJID
    ) async throws -> AttachmentContent {
        try requireActiveAccount(account)
        let generation = currentGeneration(for: account)
        let key = Key(account: account, attachmentID: attachment.attachmentID)
        automaticDownloadExclusions.remove(key)
        if attachment.plainByteCount > Self.openLimit {
            throw AttachmentHTTPError.tooLarge
        }
        do {
            let downloadedContent = try await ensureDownloaded(
                attachment,
                account: account,
                maximumByteCount: Self.openLimit,
                automatic: false
            )
            try requireCurrentGeneration(generation, account: account)
            if let downloadedContent {
                return downloadedContent
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            try requireCurrentGeneration(generation, account: account)
            fail(attachment, account: account, error: error)
            throw error
        }
        do {
            let content = try await resolveStoredContent(
                attachment,
                account: account,
                maximumPlainByteCount: Self.openLimit,
                priority: .userInitiated
            )
            try requireCurrentGeneration(generation, account: account)
            let metadata = localMetadata(for: attachment, content: content)
            try await cachePreviewIfNeeded(
                metadata.thumbnailData,
                attachment: attachment,
                account: account,
                generation: generation
            )
            await cacheDisplayPreviewIfNeeded(
                metadata.displayPreviewData,
                attachmentID: attachment.attachmentID,
                account: account
            )
            try requireCurrentGeneration(generation, account: account)
            updateAvailable(metadata, attachment: attachment, account: account)
            return content
        } catch let error as XMPPError
            where error.code == Int32(AXC_STATUS_BUFFER_TOO_SMALL.rawValue)
        {
            throw AttachmentHTTPError.tooLarge
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            try requireCurrentGeneration(generation, account: account)
            await store.removeAttachment(
                attachmentID: attachment.attachmentID,
                account: account
            )
            do {
                let downloadedContent = try await ensureDownloaded(
                    attachment,
                    account: account,
                    maximumByteCount: Self.openLimit,
                    automatic: false
                )
                try requireCurrentGeneration(generation, account: account)
                if let downloadedContent {
                    return downloadedContent
                }
                let content = try await resolveStoredContent(
                    attachment,
                    account: account,
                    maximumPlainByteCount: Self.openLimit,
                    priority: .userInitiated
                )
                try requireCurrentGeneration(generation, account: account)
                let metadata = localMetadata(for: attachment, content: content)
                try await cachePreviewIfNeeded(
                    metadata.thumbnailData,
                    attachment: attachment,
                    account: account,
                    generation: generation
                )
                await cacheDisplayPreviewIfNeeded(
                    metadata.displayPreviewData,
                    attachmentID: attachment.attachmentID,
                    account: account
                )
                try requireCurrentGeneration(generation, account: account)
                updateAvailable(metadata, attachment: attachment, account: account)
                return content
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                try requireCurrentGeneration(generation, account: account)
                fail(attachment, account: account, error: error)
                throw error
            }
        }
    }
}

private extension AttachmentService {
    func executeSend(
        body: String?,
        attachments: [MessageAttachmentDraft],
        localID: String,
        to dialogJID: BareJID,
        account: BareJID
    ) async throws -> [MessageAttachmentDraft] {
        guard !attachments.isEmpty, attachments.count <= Int(AXC_ATTACHMENT_PUBLIC_MAX) else {
            throw XMPPError.from(code: AXC_STATUS_INVALID_ARGUMENT)
        }
        try requireActiveAccount(account)
        let generation = currentGeneration(for: account)
        var transaction: AttachmentSendTransaction

        if var stored = try await store.transaction(localID: localID, account: account) {
            guard
                stored.matches(
                    account: account,
                    dialogJID: dialogJID,
                    attachments: attachments
                )
            else {
                throw XMPPError.from(code: AXC_STATUS_INVALID_ARGUMENT)
            }
            if
                stored.phase == .submitting,
                try await runtime.messageExists(localID, account: account)
            {
                await store.removeTransaction(localID: localID, account: account)
                return stored.attachments
            }
            stored.body = body
            transaction = stored
        } else {
            transaction = AttachmentSendTransaction(
                localID: localID,
                account: account,
                dialogJID: dialogJID,
                body: body,
                attachments: attachments
            )
        }

        try await store.saveTransaction(transaction, account: account)
        publishSend(transaction, account: account, phase: .uploading)
        for index in transaction.attachments.indices
            where transaction.attachments[index].remoteURI == nil
        {
            try Task.checkCancellation()
            try requireCurrentGeneration(generation, account: account)
            let slot = try await runtime.requestHTTPUploadSlot(
                filename: uploadFilename(for: transaction.attachments[index]),
                size: UInt64(transaction.attachments[index].cipherByteCount),
                contentType: Self.ciphertextMediaType,
                account: account
            )
            let ciphertextURL = try await store.originalURL(
                attachmentID: transaction.attachments[index].attachmentID,
                account: account
            )
            try await upload(
                ciphertextURL: ciphertextURL,
                slot: slot,
                account: account
            )
            try await runtime.setAttachmentRemoteURI(
                slot.getURL.absoluteString,
                attachmentID: transaction.attachments[index].attachmentID,
                account: account
            )
            transaction.attachments[index].remoteURI = slot.getURL.absoluteString
            try await store.saveTransaction(transaction, account: account)
        }

        try Task.checkCancellation()
        try requireCurrentGeneration(generation, account: account)
        transaction.phase = .submitting
        try await store.saveTransaction(transaction, account: account)
        try Task.checkCancellation()
        try requireCurrentGeneration(generation, account: account)
        let key = SendKey(account: account, localID: localID)
        if var active = activeSends[key] {
            active.phase = .submitting
            activeSends[key] = active
        }
        publishSend(transaction, account: account, phase: .submitting)
        _ = try await runtime.sendDraft(
            transaction.body,
            attachments: transaction.attachments,
            localID: localID,
            to: dialogJID,
            account: account
        )
        await store.removeTransaction(localID: localID, account: account)
        return transaction.attachments
    }

    func resumePendingSends(account: BareJID, dialogJID: BareJID? = nil) {
        Task { [weak self] in
            await self?.resumePendingSendsNow(account: account, dialogJID: dialogJID)
        }
    }

    func resumePendingSendsNow(account: BareJID, dialogJID: BareJID?) async {
        do {
            let transactions = try await store.transactions(account: account)
            for transaction in transactions {
                guard !Task.isCancelled else { return }
                if let dialogJID, transaction.dialogJID != dialogJID.rawValue {
                    continue
                }
                guard let peer = try? BareJID(transaction.dialogJID) else {
                    await discard(transaction.attachments, account: account)
                    await store.removeTransaction(localID: transaction.localID, account: account)
                    logger.log(
                        "[attachment]",
                        .error,
                        "discarded invalid attachment transaction",
                        ["account": account.rawValue, "localID": transaction.localID],
                        nil
                    )
                    continue
                }
                do {
                    _ = try await send(
                        body: transaction.body,
                        attachments: transaction.attachments,
                        localID: transaction.localID,
                        to: peer,
                        account: account
                    )
                } catch is CancellationError {
                    return
                } catch {
                    logger.log(
                        "[attachment]",
                        .error,
                        "attachment send remains pending",
                        ["account": account.rawValue, "localID": transaction.localID],
                        ("orig", error)
                    )
                }
            }
        } catch {
            logger.log(
                "[attachment]",
                .error,
                "failed to restore attachment outbox",
                ["account": account.rawValue],
                ("orig", error)
            )
        }
    }

    func removeSubscriber(_ id: UUID) {
        subscribers.removeValue(forKey: id)
    }

    func removeSendSubscriber(_ id: UUID) {
        sendSubscribers.removeValue(forKey: id)
    }

    func sendPresentation(
        _ transaction: AttachmentSendTransaction,
        dialogJID: BareJID,
        account: BareJID,
        phase: AttachmentSendPresentationPhase? = nil
    ) -> AttachmentSendPresentation {
        let key = SendKey(account: account, localID: transaction.localID)
        let resolvedPhase: AttachmentSendPresentationPhase

        if let phase {
            resolvedPhase = phase
        } else if failedSends.contains(key) {
            resolvedPhase = .failed
        } else if let active = activeSends[key] {
            resolvedPhase = switch active.phase {
            case .uploading: .uploading
            case .submitting: .submitting
            }
        } else {
            resolvedPhase = transaction.phase == .submitting ? .submitting : .queued
        }

        return AttachmentSendPresentation(
            localID: transaction.localID,
            dialogJID: dialogJID,
            createdAt: transaction.createdAt,
            attachments: transaction.attachments,
            phase: resolvedPhase
        )
    }

    func publishSend(
        _ transaction: AttachmentSendTransaction,
        account: BareJID,
        phase: AttachmentSendPresentationPhase? = nil
    ) {
        guard let dialogJID = try? BareJID(transaction.dialogJID) else { return }
        let presentation = sendPresentation(
            transaction,
            dialogJID: dialogJID,
            account: account,
            phase: phase
        )
        logger.log(
            "[attachment]",
            .debug,
            "send presentation changed",
            [
                "account": account.rawValue,
                "attachments": presentation.attachments.map(\.attachmentID).joined(separator: ","),
                "dialog": dialogJID.rawValue,
                "localID": presentation.localID,
                "phase": String(describing: presentation.phase),
                "subscribers": String(sendSubscribers.count)
            ],
            nil
        )
        for continuation in sendSubscribers.values {
            continuation.yield(.changed(account, presentation))
        }
    }

    @discardableResult
    func publishStoredSend(
        localID: String,
        account: BareJID,
        phase: AttachmentSendPresentationPhase? = nil
    ) async -> Bool {
        guard let transaction = try? await store.transaction(localID: localID, account: account) else {
            return false
        }
        if phase == .failed {
            failedSends.insert(SendKey(account: account, localID: localID))
        }
        publishSend(transaction, account: account, phase: phase)
        return true
    }

    func publishSendRemoved(account: BareJID, localID: String) {
        logger.log(
            "[attachment]",
            .debug,
            "send presentation removed",
            [
                "account": account.rawValue,
                "localID": localID,
                "subscribers": String(sendSubscribers.count)
            ],
            nil
        )
        for continuation in sendSubscribers.values {
            continuation.yield(.removed(account, localID))
        }
    }

    func resolveStoredContent(
        _ attachment: AttachmentSnapshot,
        account: BareJID,
        maximumPlainByteCount: Int64,
        priority: TaskPriority
    ) async throws -> AttachmentContent {
        let key = Key(account: account, attachmentID: attachment.attachmentID)
        let store = store
        let runtime = runtime
        return try await contentResolutions.value(
            for: key,
            maximumByteCount: maximumPlainByteCount
        ) {
            let url = try await store.originalURL(
                attachmentID: attachment.attachmentID,
                account: account
            )
            let client = try await runtime.attachmentClientHandle(account: account)
            try Task.checkCancellation()
            let data = try await attachmentDetachedValue(priority: priority) {
                try AttachmentCryptoBridge.decrypt(
                    client: client.pointer,
                    sourceURL: url,
                    attachmentID: attachment.attachmentID,
                    asset: AXC_ATTACHMENT_ASSET_ORIGINAL,
                    maximumPlainByteCount: maximumPlainByteCount
                )
            }
            let mediaType = AttachmentMediaInspector.mediaType(
                for: data,
                declared: AttachmentMetadata.mediaType(for: attachment)
            )
            return AttachmentContent(
                data: data,
                name: AttachmentMediaInspector.name(
                    for: attachment,
                    mediaType: mediaType
                ),
                mediaType: mediaType
            )
        }
    }

    func resolvePreviewData(
        _ attachment: AttachmentSnapshot,
        account: BareJID
    ) async throws -> Data? {
        let hasLocalPreview = await store.containsPreview(
            attachmentID: attachment.attachmentID,
            account: account
        )
        guard hasLocalPreview || attachment.hasWirePreview else { return nil }
        let key = Key(account: account, attachmentID: attachment.attachmentID)
        let store = store
        let runtime = runtime
        return try await previewResolutions.value(
            for: key,
            maximumByteCount: Int64(AXC_ATTACHMENT_PUBLIC_PREVIEW_MAX_BYTES)
        ) {
            if
                !(await store.containsPreview(
                    attachmentID: attachment.attachmentID,
                    account: account
                ))
            {
                guard attachment.hasWirePreview else {
                    throw CocoaError(.fileNoSuchFile)
                }
                let destinationURL = try await store.previewURL(
                    attachmentID: attachment.attachmentID,
                    account: account
                )
                let client = try await runtime.attachmentClientHandle(account: account)
                try Task.checkCancellation()
                _ = try await attachmentDetachedValue(priority: .utility) {
                    try AttachmentCryptoBridge.encryptWirePreview(
                        client: client.pointer,
                        attachmentID: attachment.attachmentID,
                        destinationURL: destinationURL
                    )
                }
            }

            let url = try await store.existingPreviewURL(
                attachmentID: attachment.attachmentID,
                account: account
            )
            let client = try await runtime.attachmentClientHandle(account: account)
            try Task.checkCancellation()
            return try await attachmentDetachedValue(priority: .utility) {
                try AttachmentCryptoBridge.decrypt(
                    client: client.pointer,
                    sourceURL: url,
                    attachmentID: attachment.attachmentID,
                    asset: AXC_ATTACHMENT_ASSET_PREVIEW,
                    maximumPlainByteCount: Int64(AXC_ATTACHMENT_PUBLIC_PREVIEW_MAX_BYTES)
                )
            }
        }
    }

    func localMetadata(
        for attachment: AttachmentSnapshot,
        content: AttachmentContent
    ) -> AttachmentLocalMetadata {
        let inspection = AttachmentMediaInspector.inspect(
            data: content.data,
            declared: content.mediaType
        )
        return AttachmentLocalMetadata(
            name: AttachmentMediaInspector.name(
                for: attachment,
                mediaType: inspection.mediaType
            ),
            mediaType: inspection.mediaType,
            byteCount: Int64(content.data.count),
            width: inspection.width,
            height: inspection.height,
            thumbnailData: inspection.thumbnailData,
            displayPreviewData: inspection.displayPreviewData
        )
    }

    func localMetadata(for attachment: AttachmentSnapshot) -> AttachmentLocalMetadata {
        let mediaType = AttachmentMetadata.mediaType(for: attachment)
            ?? "application/octet-stream"
        let byteCount: Int64
        if attachment.plainByteCount >= 0 {
            byteCount = attachment.plainByteCount
        } else if attachment.cipherByteCount >= 0 {
            byteCount = attachment.cipherByteCount
        } else {
            byteCount = -1
        }
        return AttachmentLocalMetadata(
            name: AttachmentMetadata.name(for: attachment, mediaType: mediaType),
            mediaType: mediaType,
            byteCount: byteCount,
            width: attachment.width,
            height: attachment.height,
            thumbnailData: nil,
            displayPreviewData: nil
        )
    }

    func cachePreviewIfNeeded(
        _ data: Data?,
        attachment: AttachmentSnapshot,
        account: BareJID,
        generation: UInt64
    ) async throws {
        guard let data else { return }
        guard
            !(await store.containsPreview(
                attachmentID: attachment.attachmentID,
                account: account
            ))
        else {
            return
        }
        do {
            _ = try await stagePreview(
                data,
                attachmentID: attachment.attachmentID,
                account: account,
                generation: generation
            )
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            logger.log(
                "[attachment]",
                .error,
                "failed to cache attachment preview",
                ["account": account.rawValue, "attachment": attachment.attachmentID],
                ("orig", error)
            )
        }
    }

    func cacheDisplayPreviewIfNeeded(
        _ data: Data?,
        attachmentID: String,
        account: BareJID
    ) async {
        guard let data else { return }
        guard
            !(await store.containsDisplayPreview(
                attachmentID: attachmentID,
                account: account
            ))
        else {
            return
        }
        do {
            try await store.installDisplayPreview(
                data,
                attachmentID: attachmentID,
                account: account
            )
        } catch {
            logger.log(
                "[attachment]",
                .error,
                "failed to cache attachment display preview",
                ["account": account.rawValue, "attachment": attachmentID],
                ("orig", error)
            )
        }
    }

    func stage(
        source: AttachmentPlainSource,
        sourceName: String,
        inspection: AttachmentMediaInspection,
        account: BareJID
    ) async throws -> MessageAttachmentDraft {
        let type = normalizedMediaType(inspection.mediaType, name: sourceName)
        let name = normalizedName(sourceName, mediaType: type)
        let generation = currentGeneration(for: account)
        let metadata = AttachmentCryptoMetadata(
            name: name,
            mediaType: type,
            durationMilliseconds: -1,
            width: inspection.width,
            height: inspection.height
        )
        let material = try await stageEncrypted(
            source: source,
            metadata: metadata,
            account: account,
            generation: generation
        )
        guard let attachmentID = material.attachmentID else {
            throw XMPPError.from(code: AXC_STATUS_INTERNAL)
        }

        if let thumbnailData = inspection.thumbnailData {
            do {
                _ = try await stagePreview(
                    thumbnailData,
                    attachmentID: attachmentID,
                    account: account,
                    generation: generation
                )
            } catch is CancellationError {
                await discardAttachment(attachmentID, account: account)
                throw CancellationError()
            } catch {
                logger.log(
                    "[attachment]",
                    .error,
                    "failed to stage attachment preview",
                    ["account": account.rawValue, "attachment": attachmentID],
                    ("orig", error)
                )
            }
        }

        await cacheDisplayPreviewIfNeeded(
            inspection.displayPreviewData,
            attachmentID: attachmentID,
            account: account
        )

        do {
            try requireCurrentGeneration(generation, account: account)
            return MessageAttachmentDraft(
                attachmentID: attachmentID,
                name: name,
                mediaType: type,
                plainByteCount: material.plainByteCount,
                cipherByteCount: material.cipherByteCount,
                durationMilliseconds: -1,
                width: inspection.width,
                height: inspection.height,
                cipherSHA256: material.cipherSHA256,
                thumbnailData: inspection.thumbnailData,
                remoteURI: nil
            )
        } catch {
            await discardAttachment(attachmentID, account: account)
            throw error
        }
    }

    func consume(_ event: XMPPEvent) async {
        guard let account = event.account, !suspendedAccounts.contains(account) else { return }
        switch event.kind {
        case .sessionReady:
            resumePendingSends(account: account)

        case .omemoDialogChanged(let dialog) where dialog.permitsSending:
            resumePendingSends(account: account, dialogJID: dialog.jid)

        case .messageChanged(let change) where change.type == .inserted:
            _ = try? await runtime.loadMessageDetail(change.localID, account: account)

        case .messageDetailLoaded(let detail):
            process(detail.message, account: account)

        default:
            break
        }
    }

    func process(_ message: MessageSnapshot, account: BareJID) {
        for attachment in message.attachments {
            let key = Key(account: account, attachmentID: attachment.attachmentID)
            if states[key] == nil {
                let state = AttachmentPresentationState.remote(attachment)
                states[key] = state
                publish(key, state: state)
            }
            let automatic = message.direction == .inbound
                && message.source != .mam
                && states[key]?.phase == .remote
                && !automaticDownloadExclusions.contains(key)
                && shouldAutomaticallyDownload(attachment)
            scheduleAvailabilityCheck(
                attachment,
                account: account,
                automatic: automatic
            )
        }
    }

    func scheduleAvailabilityCheck(
        _ attachment: AttachmentSnapshot,
        account: BareJID,
        automatic: Bool
    ) {
        let key = Key(account: account, attachmentID: attachment.attachmentID)
        guard states[key]?.phase != .available else { return }
        if automatic {
            automaticDownloadRequests.insert(key)
        }
        guard activeInspections[key] == nil else { return }
        let inspectionID = UUID()
        activeInspections[key] = inspectionID
        let generation = currentGeneration(for: account)
        Task { [weak self] in
            await self?.inspectAvailability(
                attachment,
                key: key,
                generation: generation,
                inspectionID: inspectionID
            )
        }
    }

    private func inspectAvailability(
        _ attachment: AttachmentSnapshot,
        key: Key,
        generation: UInt64,
        inspectionID: UUID
    ) async {
        defer {
            if activeInspections[key] == inspectionID {
                activeInspections.removeValue(forKey: key)
            }
        }
        guard accountGenerations[key.account, default: 0] == generation else { return }
        let hasCiphertext = await store.containsOriginal(
            attachmentID: attachment.attachmentID,
            account: key.account
        )
        let isAvailable: Bool
        if hasCiphertext {
            guard accountGenerations[key.account, default: 0] == generation else { return }
            isAvailable = await inspectLocalAttachment(
                attachment,
                account: key.account,
                generation: generation
            )
        } else {
            isAvailable = false
        }
        guard accountGenerations[key.account, default: 0] == generation else { return }
        let automatic = automaticDownloadRequests.remove(key) != nil
        if !isAvailable, automatic, !automaticDownloadExclusions.contains(key) {
            scheduleDownload(attachment, account: key.account)
        }
    }

    func scheduleDownload(_ attachment: AttachmentSnapshot, account: BareJID) {
        let generation = currentGeneration(for: account)
        Task { [weak self] in
            await self?.performAutomaticDownload(
                attachment,
                account: account,
                generation: generation
            )
        }
    }

    private func performAutomaticDownload(
        _ attachment: AttachmentSnapshot,
        account: BareJID,
        generation: UInt64
    ) async {
        do {
            guard let maximumByteCount = automaticDownloadMaximumByteCount else { return }
            _ = try await ensureDownloaded(
                attachment,
                account: account,
                maximumByteCount: maximumByteCount,
                automatic: true
            )
        } catch AttachmentHTTPError.tooLarge {
            guard accountGenerations[account, default: 0] == generation else { return }
            let key = Key(account: account, attachmentID: attachment.attachmentID)
            automaticDownloadExclusions.insert(key)
            update(key, phase: .remote, attachment: attachment)
        } catch is CancellationError {
            return
        } catch {
            guard accountGenerations[account, default: 0] == generation else { return }
            fail(attachment, account: account, error: error)
        }
    }

    func ensureDownloaded(
        _ attachment: AttachmentSnapshot,
        account: BareJID,
        maximumByteCount: Int64,
        automatic: Bool
    ) async throws -> AttachmentContent? {
        guard attachment.canDecrypt, attachment.remoteURL != nil else {
            throw XMPPError.from(code: AXC_STATUS_INVALID_ARGUMENT)
        }
        let key = Key(account: account, attachmentID: attachment.attachmentID)
        if let active = activeDownloads[key] {
            do {
                return try await active.task.value
            } catch AttachmentHTTPError.tooLarge where maximumByteCount > active.maximumByteCount {
                if activeDownloads[key]?.id == active.id {
                    activeDownloads.removeValue(forKey: key)
                }
            } catch {
                throw error
            }
        }
        if await store.containsOriginal(attachmentID: attachment.attachmentID, account: account) {
            return nil
        }

        let id = UUID()
        let generation = currentGeneration(for: account)
        let task = Task { [self] in
            try await performDownload(
                attachment,
                account: account,
                maximumByteCount: maximumByteCount,
                generation: generation
            )
        }
        activeDownloads[key] = ActiveDownload(
            id: id,
            maximumByteCount: maximumByteCount,
            automatic: automatic,
            task: task
        )
        do {
            let content = try await task.value
            if activeDownloads[key]?.id == id {
                activeDownloads.removeValue(forKey: key)
            }
            return content
        } catch {
            if activeDownloads[key]?.id == id {
                activeDownloads.removeValue(forKey: key)
            }
            throw error
        }
    }

    func performDownload(
        _ attachment: AttachmentSnapshot,
        account: BareJID,
        maximumByteCount: Int64,
        generation: UInt64
    ) async throws -> AttachmentContent {
        guard let remoteURL = attachment.remoteURL, maximumByteCount > 0 else {
            throw XMPPError.from(code: AXC_STATUS_INVALID_ARGUMENT)
        }
        let maximumCipherByteCount = Self.maximumCipherByteCount(
            forPlaintextLimit: maximumByteCount
        )
        if
            attachment.plainByteCount > maximumByteCount
            || attachment.cipherByteCount > maximumCipherByteCount
        {
            throw AttachmentHTTPError.tooLarge
        }
        let downloadByteCount = attachment.cipherByteCount > 0
            ? attachment.cipherByteCount
            : maximumCipherByteCount
        let key = Key(account: account, attachmentID: attachment.attachmentID)
        update(key, phase: .downloading, attachment: attachment)
        let ciphertext: Data
        do {
            ciphertext = try await http.download(
                from: remoteURL,
                maximumByteCount: downloadByteCount
            )
        } catch {
            try Task.checkCancellation()
            try requireCurrentGeneration(generation, account: account)
            throw error
        }

        let client = try await runtime.attachmentClientHandle(account: account)
        try Task.checkCancellation()
        try requireCurrentGeneration(generation, account: account)
        let data = try await attachmentDetachedValue(priority: .utility) {
            try AttachmentCryptoBridge.decrypt(
                client: client.pointer,
                ciphertext: ciphertext,
                attachmentID: attachment.attachmentID,
                asset: AXC_ATTACHMENT_ASSET_ORIGINAL,
                maximumPlainByteCount: maximumByteCount
            )
        }
        let mediaType = AttachmentMediaInspector.mediaType(
            for: data,
            declared: AttachmentMetadata.mediaType(for: attachment)
        )
        let content = AttachmentContent(
            data: data,
            name: AttachmentMediaInspector.name(for: attachment, mediaType: mediaType),
            mediaType: mediaType
        )
        try Task.checkCancellation()
        try requireCurrentGeneration(generation, account: account)
        let metadata = localMetadata(for: attachment, content: content)
        try await store.installCiphertext(
            ciphertext,
            attachmentID: attachment.attachmentID,
            account: account
        )
        try await cachePreviewIfNeeded(
            metadata.thumbnailData,
            attachment: attachment,
            account: account,
            generation: generation
        )
        await cacheDisplayPreviewIfNeeded(
            metadata.displayPreviewData,
            attachmentID: attachment.attachmentID,
            account: account
        )
        guard accountGenerations[account, default: 0] == generation else {
            await store.removeAttachment(
                attachmentID: attachment.attachmentID,
                account: account
            )
            throw CancellationError()
        }
        updateAvailable(metadata, attachment: attachment, account: account)
        return content
    }

    func inspectLocalAttachment(
        _ attachment: AttachmentSnapshot,
        account: BareJID,
        generation: UInt64
    ) async -> Bool {
        guard
            await store.containsOriginal(
                attachmentID: attachment.attachmentID,
                account: account
            )
        else {
            return false
        }
        var metadata = localMetadata(for: attachment)
        var displayPreviewData = try? await store.displayPreviewData(
            attachmentID: attachment.attachmentID,
            account: account
        )
        if displayPreviewData == nil, metadata.mediaType.hasPrefix("image/") {
            if
                let content = try? await resolveStoredContent(
                    attachment,
                    account: account,
                    maximumPlainByteCount: Self.openLimit,
                    priority: .utility
                )
            {
                let inspection = AttachmentMediaInspector.inspect(
                    data: content.data,
                    declared: content.mediaType
                )
                displayPreviewData = inspection.displayPreviewData
                await cacheDisplayPreviewIfNeeded(
                    displayPreviewData,
                    attachmentID: attachment.attachmentID,
                    account: account
                )
                metadata = AttachmentLocalMetadata(
                    name: AttachmentMediaInspector.name(
                        for: attachment,
                        mediaType: inspection.mediaType
                    ),
                    mediaType: inspection.mediaType,
                    byteCount: Int64(content.data.count),
                    width: inspection.width,
                    height: inspection.height,
                    thumbnailData: inspection.thumbnailData,
                    displayPreviewData: displayPreviewData
                )
            }
        }
        if
            metadata.thumbnailData == nil, let thumbnailData = try? await resolvePreviewData(
                attachment,
                account: account
            )
        {
            metadata = AttachmentLocalMetadata(
                name: metadata.name,
                mediaType: metadata.mediaType,
                byteCount: metadata.byteCount,
                width: metadata.width,
                height: metadata.height,
                thumbnailData: thumbnailData,
                displayPreviewData: displayPreviewData
            )
        } else if metadata.displayPreviewData == nil, displayPreviewData != nil {
            metadata = AttachmentLocalMetadata(
                name: metadata.name,
                mediaType: metadata.mediaType,
                byteCount: metadata.byteCount,
                width: metadata.width,
                height: metadata.height,
                thumbnailData: metadata.thumbnailData,
                displayPreviewData: displayPreviewData
            )
        }
        guard accountGenerations[account, default: 0] == generation else { return false }
        updateAvailable(metadata, attachment: attachment, account: account)
        return true
    }

    func updateAvailable(
        _ metadata: AttachmentLocalMetadata,
        attachment: AttachmentSnapshot,
        account: BareJID
    ) {
        let key = Key(account: account, attachmentID: attachment.attachmentID)
        let state = metadata.presentationState
        states[key] = state
        publish(key, state: state)
    }

    private func update(
        _ key: Key,
        phase: AttachmentPhase,
        attachment: AttachmentSnapshot
    ) {
        let current = states[key] ?? AttachmentPresentationState.remote(attachment)
        let state = AttachmentPresentationState(
            phase: phase,
            name: current.name,
            mediaType: current.mediaType,
            byteCount: current.byteCount,
            thumbnailData: current.thumbnailData
        )
        states[key] = state
        publish(key, state: state)
    }

    func fail(_ attachment: AttachmentSnapshot, account: BareJID, error: any Error) {
        let key = Key(account: account, attachmentID: attachment.attachmentID)
        update(key, phase: .failed, attachment: attachment)
        logger.log(
            "[attachment]",
            .error,
            "attachment operation failed",
            [
                "account": account.rawValue,
                "attachment": attachment.attachmentID,
                "error": error.localizedDescription
            ],
            nil
        )
    }

    private func publish(_ key: Key, state: AttachmentPresentationState) {
        logger.log(
            "[attachment]",
            .debug,
            "attachment presentation changed",
            [
                "account": key.account.rawValue,
                "attachment": key.attachmentID,
                "phase": String(describing: state.phase),
                "bytes": String(state.byteCount),
                "thumbnail": String(state.thumbnailData != nil)
            ],
            nil
        )
        let event = AttachmentServiceEvent(
            account: key.account,
            attachmentID: key.attachmentID,
            state: state
        )
        for continuation in subscribers.values {
            continuation.yield(event)
        }
    }

    func upload(
        ciphertextURL: URL,
        slot: HTTPUploadSlot,
        account: BareJID
    ) async throws {
        let id = UUID()
        let http = http
        let task = Task {
            try await http.upload(
                ciphertextURL: ciphertextURL,
                slot: slot,
                contentType: Self.ciphertextMediaType
            )
        }
        activeUploads[account, default: [:]][id] = task
        defer {
            activeUploads[account]?.removeValue(forKey: id)
            if activeUploads[account]?.isEmpty == true {
                activeUploads.removeValue(forKey: account)
            }
        }
        try await task.value
    }

    func stageEncrypted(
        source: AttachmentPlainSource,
        metadata: AttachmentCryptoMetadata,
        account: BareJID,
        generation: UInt64
    ) async throws -> AttachmentCryptoMaterial {
        let destinationURL = try await store.temporaryOriginalURL(account: account)
        let client = try await runtime.attachmentClientHandle(account: account)
        try Task.checkCancellation()
        try requireCurrentGeneration(generation, account: account)

        let id = UUID()
        let task = Task { [runtime, store] in
            var attachmentID: String?
            do {
                let material = try await attachmentDetachedValue(priority: .userInitiated) {
                    try AttachmentCryptoBridge.encryptOriginal(
                        client: client.pointer,
                        source: source,
                        metadata: metadata,
                        destinationURL: destinationURL
                    )
                }
                attachmentID = material.attachmentID
                guard let attachmentID else {
                    throw XMPPError.from(code: AXC_STATUS_INTERNAL)
                }
                try Task.checkCancellation()
                try await store.installStagedOriginal(
                    destinationURL,
                    attachmentID: attachmentID,
                    account: account
                )
                return material
            } catch {
                await store.removeTemporary(destinationURL)
                if let attachmentID {
                    try? await runtime.discardAttachment(attachmentID, account: account)
                }
                throw error
            }
        }
        activeStages[account, default: [:]][id] = task
        defer {
            activeStages[account]?.removeValue(forKey: id)
            if activeStages[account]?.isEmpty == true {
                activeStages.removeValue(forKey: account)
            }
        }
        return try await task.value
    }

    func stagePreview(
        _ data: Data,
        attachmentID: String,
        account: BareJID,
        generation: UInt64
    ) async throws -> AttachmentCryptoMaterial {
        let destinationURL = try await store.previewURL(
            attachmentID: attachmentID,
            account: account
        )
        let client = try await runtime.attachmentClientHandle(account: account)
        try Task.checkCancellation()
        try requireCurrentGeneration(generation, account: account)

        let id = UUID()
        let task = Task {
            try await attachmentDetachedValue(priority: .utility) {
                try AttachmentCryptoBridge.encryptPreview(
                    client: client.pointer,
                    attachmentID: attachmentID,
                    data: data,
                    destinationURL: destinationURL
                )
            }
        }
        activeStages[account, default: [:]][id] = task
        defer {
            activeStages[account]?.removeValue(forKey: id)
            if activeStages[account]?.isEmpty == true {
                activeStages.removeValue(forKey: account)
            }
        }
        return try await task.value
    }

    func discardAttachment(_ attachmentID: String, account: BareJID) async {
        do {
            try await runtime.discardAttachment(attachmentID, account: account)
            await store.removeAttachment(attachmentID: attachmentID, account: account)
        } catch {
            logger.log(
                "[attachment]",
                .error,
                "failed to discard staged attachment",
                ["account": account.rawValue, "attachment": attachmentID],
                ("orig", error)
            )
        }
    }

    func currentGeneration(for account: BareJID) -> UInt64 {
        if let generation = accountGenerations[account] {
            return generation
        }
        accountGenerations[account] = 0
        return 0
    }

    func requireActiveAccount(_ account: BareJID) throws {
        guard !suspendedAccounts.contains(account) else {
            throw CancellationError()
        }
    }

    func requireCurrentGeneration(_ generation: UInt64, account: BareJID) throws {
        guard accountGenerations[account, default: 0] == generation else {
            throw CancellationError()
        }
    }

    var automaticDownloadMaximumByteCount: Int64? {
        guard automaticDownloadPolicy.enabled else { return nil }
        switch automaticDownloadNetwork {
        case .wifi:
            return automaticDownloadPolicy.wifiMaximumByteCount

        case .cellular:
            return automaticDownloadPolicy.cellularMaximumByteCount
        }
    }

    func restrictsAutomaticDownloads(from previousLimit: Int64?) -> Bool {
        switch (previousLimit, automaticDownloadMaximumByteCount) {
        case (.some, .none):
            true

        case let (.some(previous), .some(current)):
            current < previous

        default:
            false
        }
    }

    func shouldAutomaticallyDownload(_ attachment: AttachmentSnapshot) -> Bool {
        guard
            attachment.canDecrypt,
            let maximumByteCount = automaticDownloadMaximumByteCount
        else {
            return false
        }
        if attachment.plainByteCount >= 0 {
            return attachment.plainByteCount <= maximumByteCount
        }
        if attachment.cipherByteCount >= 0 {
            return attachment.cipherByteCount <= Self.maximumCipherByteCount(
                forPlaintextLimit: maximumByteCount
            )
        }
        return true
    }

    func cancelAutomaticDownloads() async {
        let keys = activeDownloads.compactMap { key, value in
            value.automatic ? key : nil
        }
        var tasks: [Task<AttachmentContent, Error>] = []
        for key in keys {
            guard let active = activeDownloads.removeValue(forKey: key) else { continue }
            active.task.cancel()
            tasks.append(active.task)
            guard let current = states[key], current.phase == .downloading else { continue }
            let state = AttachmentPresentationState(
                phase: .remote,
                name: current.name,
                mediaType: current.mediaType,
                byteCount: current.byteCount,
                thumbnailData: current.thumbnailData
            )
            states[key] = state
            publish(key, state: state)
        }
        for task in tasks {
            _ = try? await task.value
        }
    }

    func normalizedMediaType(_ value: String?, name: String) -> String {
        if let value = AttachmentMetadata.normalizedMediaType(value) {
            return value
        }
        let fileExtension = (name as NSString).pathExtension
        return UTType(filenameExtension: fileExtension)?.preferredMIMEType
            ?? "application/octet-stream"
    }

    func normalizedName(_ value: String, mediaType: String) -> String {
        let preferredExtension = UTType(mimeType: mediaType)?.preferredFilenameExtension
            ?? "bin"
        let fallback = "attachment." + preferredExtension
        var name = AttachmentMetadata.sanitizedName(value) ?? fallback
        let path = name as NSString
        let currentExtension = path.pathExtension.lowercased()
        let currentMediaType = UTType(filenameExtension: currentExtension)?.preferredMIMEType
        if currentExtension.isEmpty {
            name += "." + preferredExtension
        } else if currentExtension == "bin" || currentMediaType != mediaType {
            name = path.deletingPathExtension + "." + preferredExtension
        }
        while name.utf8.count > Int(AXC_ATTACHMENT_PUBLIC_NAME_MAX) {
            name.removeLast()
        }
        return name
    }

    static func maximumCipherByteCount(forPlaintextLimit maximumByteCount: Int64) -> Int64 {
        guard maximumByteCount <= Int64.max - aesGCMTagByteCount else {
            return Int64.max
        }
        return maximumByteCount + aesGCMTagByteCount
    }

    func uploadFilename(for draft: MessageAttachmentDraft) -> String {
        let digest = draft.cipherSHA256.lowerHexString
        guard
            let fileExtension = UTType(mimeType: draft.mediaType)?.preferredFilenameExtension
        else {
            return digest
        }
        return digest + "." + fileExtension
    }
}

// swiftlint:enable file_length
