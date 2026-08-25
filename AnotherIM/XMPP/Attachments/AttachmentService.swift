import another_logger_swift
import AnotherXMPPC
import Foundation
import UniformTypeIdentifiers

// swiftlint:disable file_length

struct AttachmentServiceEvent {
    let account: BareJID
    let attachmentID: String
    let state: AttachmentPresentationState
}

enum AttachmentSendCancellation {
    case absent
    case completed
    case restored([MessageAttachmentDraft])
}

struct AttachmentAutomaticDownloadPolicy: Equatable, Sendable {
    let enabled: Bool
    let wifiMaximumByteCount: Int64
    let cellularMaximumByteCount: Int64
}

enum AttachmentAutomaticDownloadNetwork: Equatable, Sendable {
    case wifi
    case cellular
}

actor AttachmentService {
    private static let previewLimit: Int64 = 32 * 1024 * 1024
    private static let openLimit: Int64 = 128 * 1024 * 1024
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
    private let logger: LogSink
    private let store: AttachmentStore
    private let http = AttachmentHTTPClient()
    private var eventTask: Task<Void, Never>?
    private var states: [Key: AttachmentPresentationState] = [:]
    private var activeDownloads: [Key: ActiveDownload] = [:]
    private let contentResolutions = AttachmentTaskCoalescer<Key, AttachmentContent>()
    private var activeStages: [BareJID: [UUID: Task<AttachmentCryptoMaterial, Error>]] = [:]
    private var activeUploads: [BareJID: [UUID: Task<Void, Error>]] = [:]
    private var activeInspections: [Key: UUID] = [:]
    private var automaticDownloadRequests = Set<Key>()
    private var automaticDownloadExclusions = Set<Key>()
    private var activeSends: [SendKey: ActiveSend] = [:]
    private var automaticDownloadPolicy: AttachmentAutomaticDownloadPolicy
    private var automaticDownloadNetwork: AttachmentAutomaticDownloadNetwork = .cellular
    private var accountGenerations: [BareJID: UInt64] = [:]
    private var initializedAccounts = Set<BareJID>()
    private var suspendedAccounts = Set<BareJID>()
    private var subscribers: [UUID: AsyncStream<AttachmentServiceEvent>.Continuation] = [:]

    init(
        runtime: XMPPRuntime,
        logger: LogSink,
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

        let id = UUID()
        let task = Task { [self] in
            try await executeSend(
                body: body,
                attachments: attachments,
                localID: localID,
                to: dialogJID,
                account: account
            )
        }
        activeSends[key] = ActiveSend(id: id, task: task, phase: .uploading)
        defer {
            if activeSends[key]?.id == id {
                activeSends.removeValue(forKey: key)
            }
        }
        return try await task.value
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
            return .absent
        }
        if
            transaction.phase == .submitting,
            try await runtime.messageExists(localID, account: account)
        {
            await store.removeTransaction(localID: localID, account: account)
            return .completed
        }

        let restored = try await store.demote(transaction.attachments, account: account)
        await store.removeTransaction(localID: localID, account: account)
        return .restored(restored)
    }

    func discardSend(
        localID: String?,
        attachments: [MessageAttachmentDraft],
        account: BareJID
    ) async {
        guard let localID else {
            await store.discard(attachments, account: account)
            return
        }
        do {
            switch try await cancelSend(localID: localID, account: account) {
            case .absent:
                await store.discard(attachments, account: account)

            case .completed:
                break

            case .restored(let restored):
                await store.discard(restored, account: account)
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
        await store.discard(draft, account: account)
    }

    func discard(_ drafts: [MessageAttachmentDraft], account: BareJID) async {
        await store.discard(drafts, account: account)
    }

    func resumeAccount(_ account: BareJID) async {
        suspendedAccounts.remove(account)
        _ = currentGeneration(for: account)
        guard initializedAccounts.insert(account).inserted else { return }
        do {
            try await store.pruneUnreferencedDrafts(account: account)
        } catch {
            logger.log(
                "[attachment]",
                .error,
                "failed to prune stale attachment drafts",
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

    func presentation(
        for attachment: AttachmentSnapshot,
        account: BareJID
    ) async -> AttachmentPresentationState {
        let key = Key(account: account, attachmentID: attachment.attachmentID)
        if let metadata = await restoredMetadata(for: attachment, account: account) {
            let state = metadata.presentationState
            states[key] = state
            return state
        }
        if
            let state = states[key],
            state.phase != .downloading || activeDownloads[key] != nil
        {
            return state
        }
        let state = AttachmentPresentationState.remote(attachment)
        states[key] = state
        scheduleAvailabilityCheck(attachment, account: account, automatic: false)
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
            try await store.saveMetadata(metadata, attachment: attachment, account: account)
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
                try await store.saveMetadata(metadata, attachment: attachment, account: account)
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
            let ciphertextURL = try await store.ciphertextURL(
                for: transaction.attachments[index],
                account: account
            )
            try await upload(
                ciphertextURL: ciphertextURL,
                slot: slot,
                account: account
            )
            transaction.attachments[index].remoteURI = slot.getURL.absoluteString
            try await store.saveTransaction(transaction, account: account)
        }

        try Task.checkCancellation()
        try requireCurrentGeneration(generation, account: account)
        if
            transaction.attachments.contains(where: { attachment in
                if case .draft = attachment.storage {
                    return true
                }
                return false
            })
        {
            transaction.attachments = try await store.promote(
                transaction.attachments,
                localID: localID,
                account: account
            )
        }
        transaction.phase = .submitting
        try await store.saveTransaction(transaction, account: account)
        try Task.checkCancellation()
        try requireCurrentGeneration(generation, account: account)
        let key = SendKey(account: account, localID: localID)
        if var active = activeSends[key] {
            active.phase = .submitting
            activeSends[key] = active
        }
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
                    await store.discard(transaction.attachments, account: account)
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

    func resolveStoredContent(
        _ attachment: AttachmentSnapshot,
        account: BareJID,
        maximumPlainByteCount: Int64,
        priority: TaskPriority
    ) async throws -> AttachmentContent {
        let key = Key(account: account, attachmentID: attachment.attachmentID)
        let store = store
        return try await contentResolutions.value(
            for: key,
            maximumByteCount: maximumPlainByteCount
        ) {
            let url = try await store.ciphertextURL(
                for: attachment.attachmentID,
                account: account
            )
            return try await attachmentDetachedValue(priority: priority) {
                try AttachmentCryptoBridge.decrypt(
                    sourceURL: url,
                    attachment: attachment,
                    maximumPlainByteCount: maximumPlainByteCount
                )
            }
        }
    }

    func restoredMetadata(
        for attachment: AttachmentSnapshot,
        account: BareJID
    ) async -> AttachmentLocalMetadata? {
        do {
            return try await store.metadata(for: attachment, account: account)
        } catch {
            await store.removeAttachment(
                attachmentID: attachment.attachmentID,
                account: account
            )
            logger.log(
                "[attachment]",
                .error,
                "local attachment metadata rejected",
                [
                    "account": account.rawValue,
                    "attachment": attachment.attachmentID,
                    "error": error.localizedDescription
                ],
                nil
            )
            return nil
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
            thumbnailData: inspection.thumbnailData
                ?? AttachmentMetadata.thumbnailData(for: attachment)
        )
    }

    func localMetadata(for attachment: AttachmentSnapshot) -> AttachmentLocalMetadata {
        let mediaType = AttachmentMetadata.mediaType(for: attachment)
            ?? "application/octet-stream"
        let byteCount: Int64
        if attachment.plainByteCount >= 0 {
            byteCount = attachment.plainByteCount
        } else if attachment.cipherByteCount >= Int64(AXC_ATTACHMENT_PUBLIC_GCM_TAG_SIZE) {
            byteCount = attachment.cipherByteCount - Int64(AXC_ATTACHMENT_PUBLIC_GCM_TAG_SIZE)
        } else {
            byteCount = -1
        }
        return AttachmentLocalMetadata(
            name: AttachmentMetadata.name(for: attachment, mediaType: mediaType),
            mediaType: mediaType,
            byteCount: byteCount,
            width: attachment.width,
            height: attachment.height,
            thumbnailData: AttachmentMetadata.thumbnailData(for: attachment)
        )
    }

    func stage(
        source: AttachmentPlainSource,
        sourceName: String,
        inspection: AttachmentMediaInspection,
        account: BareJID
    ) async throws -> MessageAttachmentDraft {
        let id = UUID()
        let type = normalizedMediaType(inspection.mediaType, name: sourceName)
        let name = normalizedName(sourceName, mediaType: type)
        let generation = currentGeneration(for: account)
        let material: AttachmentCryptoMaterial
        do {
            material = try await stageEncrypted(
                source: source,
                draftID: id,
                account: account
            )
        } catch {
            try Task.checkCancellation()
            try requireCurrentGeneration(generation, account: account)
            throw error
        }
        let draft = MessageAttachmentDraft(
            id: id,
            storage: .draft(id),
            name: name,
            mediaType: type,
            plainByteCount: material.plainByteCount,
            cipherByteCount: material.cipherByteCount,
            durationMilliseconds: -1,
            width: inspection.width,
            height: inspection.height,
            key: material.key,
            iv: material.iv,
            plainSHA256: material.plainSHA256,
            cipherSHA256: material.cipherSHA256,
            thumbnailData: inspection.thumbnailData,
            thumbnailDataURI: AttachmentMediaInspector.thumbnailDataURI(for: inspection.thumbnailData),
            remoteURI: nil
        )
        do {
            try requireCurrentGeneration(generation, account: account)
            return draft
        } catch {
            await store.discard(draft, account: account)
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
        let hasCiphertext = await store.contains(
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
        if await store.contains(attachmentID: attachment.attachmentID, account: account) {
            return nil
        }

        let id = UUID()
        let generation = currentGeneration(for: account)
        let task = Task { [self] in
            try await performDownload(
                attachment,
                account: account,
                maximumByteCount: maximumByteCount,
                automatic: automatic,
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
        automatic: Bool,
        generation: UInt64
    ) async throws -> AttachmentContent {
        guard let remoteURL = attachment.remoteURL else {
            throw XMPPError.from(code: AXC_STATUS_INVALID_ARGUMENT)
        }
        if
            automatic,
            attachment.cipherByteCount >= 0,
            attachment.cipherByteCount > maximumByteCount + Int64(AXC_ATTACHMENT_PUBLIC_GCM_TAG_SIZE)
        {
            throw AttachmentHTTPError.tooLarge
        }
        let key = Key(account: account, attachmentID: attachment.attachmentID)
        update(key, phase: .downloading, attachment: attachment)
        let ciphertext: Data
        do {
            ciphertext = try await http.download(
                from: remoteURL,
                maximumByteCount: maximumByteCount + Int64(AXC_ATTACHMENT_PUBLIC_GCM_TAG_SIZE)
            )
        } catch {
            try Task.checkCancellation()
            try requireCurrentGeneration(generation, account: account)
            throw error
        }
        let content = try await attachmentDetachedValue(priority: .utility) {
            try AttachmentCryptoBridge.decrypt(
                ciphertext: ciphertext,
                attachment: attachment,
                maximumPlainByteCount: maximumByteCount
            )
        }
        try Task.checkCancellation()
        guard accountGenerations[account, default: 0] == generation else {
            throw CancellationError()
        }
        let metadata = localMetadata(for: attachment, content: content)
        try await store.installCiphertext(
            ciphertext,
            metadata: metadata,
            attachment: attachment,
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
        let key = Key(account: account, attachmentID: attachment.attachmentID)
        if let metadata = await restoredMetadata(for: attachment, account: account) {
            guard accountGenerations[account, default: 0] == generation else { return false }
            updateAvailable(metadata, attachment: attachment, account: account)
            return true
        }
        guard await store.contains(attachmentID: attachment.attachmentID, account: account) else {
            return false
        }
        if attachment.plainByteCount > Self.previewLimit {
            do {
                let metadata = localMetadata(for: attachment)
                try await store.saveMetadata(metadata, attachment: attachment, account: account)
                guard accountGenerations[account, default: 0] == generation else { return false }
                updateAvailable(metadata, attachment: attachment, account: account)
                return true
            } catch {
                await store.removeAttachment(
                    attachmentID: attachment.attachmentID,
                    account: account
                )
                return false
            }
        }
        do {
            let content = try await resolveStoredContent(
                attachment,
                account: account,
                maximumPlainByteCount: Self.previewLimit,
                priority: .utility
            )
            let metadata = localMetadata(for: attachment, content: content)
            try await store.saveMetadata(metadata, attachment: attachment, account: account)
            guard accountGenerations[account, default: 0] == generation else { return false }
            updateAvailable(metadata, attachment: attachment, account: account)
            return true
        } catch let error as XMPPError
            where error.code == Int32(AXC_STATUS_BUFFER_TOO_SMALL.rawValue)
        {
            do {
                let metadata = localMetadata(for: attachment)
                try await store.saveMetadata(metadata, attachment: attachment, account: account)
                guard accountGenerations[account, default: 0] == generation else { return false }
                updateAvailable(metadata, attachment: attachment, account: account)
                return true
            } catch {
                await store.removeAttachment(
                    attachmentID: attachment.attachmentID,
                    account: account
                )
                return false
            }
        } catch is CancellationError {
            return false
        } catch {
            guard accountGenerations[account, default: 0] == generation else { return false }
            await store.removeAttachment(
                attachmentID: attachment.attachmentID,
                account: account
            )
            guard accountGenerations[account, default: 0] == generation else { return false }
            fail(attachment, account: account, error: error)
            return false
        }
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
        draftID: UUID,
        account: BareJID
    ) async throws -> AttachmentCryptoMaterial {
        let id = UUID()
        let task = Task {
            try await store.stage(
                source: source,
                draftID: draftID,
                account: account
            )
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
            return attachment.cipherByteCount
                <= maximumByteCount + Int64(AXC_ATTACHMENT_PUBLIC_GCM_TAG_SIZE)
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

    func uploadFilename(for draft: MessageAttachmentDraft) -> String {
        let preferredExtension = UTType(mimeType: draft.mediaType)?.preferredFilenameExtension
        let declaredExtension = (draft.name as NSString).pathExtension
        let fileExtension = safeFilenameExtension(preferredExtension)
            ?? safeFilenameExtension(declaredExtension)
        let base = UUID().uuidString.lowercased()
        return fileExtension.map { base + "." + $0 } ?? base
    }

    func safeFilenameExtension(_ value: String?) -> String? {
        guard let value else { return nil }
        let normalized = value.lowercased()
        guard
            1 ... 16 ~= normalized.count,
            normalized.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) })
        else {
            return nil
        }
        return normalized
    }
}

// swiftlint:enable file_length
