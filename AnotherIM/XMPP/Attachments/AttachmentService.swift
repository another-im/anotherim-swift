import AnotherXMPPC
import another_logger_swift
import Foundation
import UniformTypeIdentifiers

struct AttachmentServiceEvent: Sendable {
    let account: BareJID
    let attachmentID: String
    let state: AttachmentPresentationState
}

actor AttachmentService {
    static let automaticDownloadLimit: Int64 = 10 * 1024 * 1024
    private static let previewLimit: Int64 = 32 * 1024 * 1024
    private static let openLimit: Int64 = 128 * 1024 * 1024
    private static let ciphertextMediaType = "application/octet-stream"

    private struct Key: Hashable, Sendable {
        let account: BareJID
        let attachmentID: String
    }

    private struct ActiveDownload {
        let id: UUID
        let maximumByteCount: Int64
        let task: Task<AttachmentContent, Error>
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
    private var uploadGates: [BareJID: AttachmentUploadGate] = [:]
    private var accountGenerations: [BareJID: UInt64] = [:]
    private var suspendedAccounts = Set<BareJID>()
    private var subscribers: [UUID: AsyncStream<AttachmentServiceEvent>.Continuation] = [:]

    init(runtime: XMPPRuntime, logger: LogSink, store: AttachmentStore) {
        self.runtime = runtime
        self.logger = logger
        self.store = store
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

    func prepareForSend(
        _ source: [MessageAttachmentDraft],
        localID: String,
        account: BareJID
    ) async throws -> [MessageAttachmentDraft] {
        try requireActiveAccount(account)
        let generation = currentGeneration(for: account)
        let gate = uploadGate(for: account)
        await gate.acquire()
        var gateHeld = true
        do {
            try Task.checkCancellation()
            try requireActiveAccount(account)
            try requireCurrentGeneration(generation, account: account)
            var drafts = source
            for index in drafts.indices where drafts[index].remoteURI == nil {
                try requireCurrentGeneration(generation, account: account)
                let filename = uploadFilename(for: drafts[index])
                let slot = try await runtime.requestHTTPUploadSlot(
                    filename: filename,
                    size: UInt64(drafts[index].cipherByteCount),
                    contentType: Self.ciphertextMediaType,
                    account: account
                )
                try requireCurrentGeneration(generation, account: account)
                let ciphertextURL = try await store.ciphertextURL(
                    for: drafts[index],
                    account: account
                )
                try requireCurrentGeneration(generation, account: account)
                try await upload(
                    ciphertextURL: ciphertextURL,
                    slot: slot,
                    account: account
                )
                try requireCurrentGeneration(generation, account: account)
                drafts[index].remoteURI = slot.getURL.absoluteString
            }
            try requireCurrentGeneration(generation, account: account)
            let promoted = try await store.promote(
                drafts,
                localID: localID,
                account: account
            )
            do {
                try requireCurrentGeneration(generation, account: account)
                await gate.release()
                gateHeld = false
                try requireCurrentGeneration(generation, account: account)
                return promoted
            } catch {
                await store.discard(promoted, account: account)
                throw error
            }
        } catch {
            if gateHeld {
                await gate.release()
            }
            try requireCurrentGeneration(generation, account: account)
            throw error
        }
    }

    func discard(_ draft: MessageAttachmentDraft, account: BareJID) async {
        await store.discard(draft, account: account)
    }

    func discard(_ drafts: [MessageAttachmentDraft], account: BareJID) async {
        await store.discard(drafts, account: account)
    }

    func resumeAccount(_ account: BareJID) {
        suspendedAccounts.remove(account)
        _ = currentGeneration(for: account)
    }

    func suspendAccount(_ account: BareJID) async {
        suspendedAccounts.insert(account)
        accountGenerations[account, default: 0] &+= 1
        activeInspections = activeInspections.filter { $0.key.account != account }
        automaticDownloadRequests = automaticDownloadRequests.filter { $0.account != account }
        let keys = activeDownloads.keys.filter { $0.account == account }
        for key in keys {
            activeDownloads.removeValue(forKey: key)?.task.cancel()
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
        if let uploads = activeUploads.removeValue(forKey: account) {
            for task in uploads.values {
                task.cancel()
            }
        }
        if let stages = activeStages.removeValue(forKey: account) {
            for task in stages.values {
                task.cancel()
            }
        }
    }

    func lock() async throws {
        let accounts = Set(accountGenerations.keys)
            .union(states.keys.map(\.account))
            .union(activeDownloads.keys.map(\.account))
            .union(activeStages.keys)
            .union(activeUploads.keys)
        for account in accounts {
            await suspendAccount(account)
        }
        await contentResolutions.cancelAll()
        states.removeAll()
        activeInspections.removeAll()
        automaticDownloadRequests.removeAll()
        automaticDownloadExclusions.removeAll()
        try await store.clearDrafts()
    }

    func removeAccount(_ account: BareJID) async {
        await suspendAccount(account)
        states = states.filter { $0.key.account != account }
        activeInspections = activeInspections.filter { $0.key.account != account }
        automaticDownloadRequests = automaticDownloadRequests.filter { $0.account != account }
        automaticDownloadExclusions = automaticDownloadExclusions.filter {
            $0.account != account
        }
        uploadGates.removeValue(forKey: account)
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
        if let state = states[key],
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
            where error.code == Int32(AXC_ERROR_BUFFER_TOO_SMALL.rawValue)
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
        } else if attachment.cipherByteCount >= Int64(AXC_ATTACHMENT_TAG_SIZE) {
            byteCount = attachment.cipherByteCount - Int64(AXC_ATTACHMENT_TAG_SIZE)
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
        case .messageChanged(let change) where change.type == .inserted:
            _ = try? await runtime.loadMessageDetail(change.localID, account: account)

        case .messageDetailLoaded(let message):
            process(message, account: account)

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
            _ = try await ensureDownloaded(
                attachment,
                account: account,
                maximumByteCount: Self.automaticDownloadLimit,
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
            throw XMPPError.from(code: AXC_ERROR_INVALID_ARGUMENT)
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
            throw XMPPError.from(code: AXC_ERROR_INVALID_ARGUMENT)
        }
        if automatic,
           attachment.cipherByteCount >= 0,
           attachment.cipherByteCount > maximumByteCount + Int64(AXC_ATTACHMENT_TAG_SIZE)
        {
            throw AttachmentHTTPError.tooLarge
        }
        let key = Key(account: account, attachmentID: attachment.attachmentID)
        update(key, phase: .downloading, attachment: attachment)
        let ciphertext: Data
        do {
            ciphertext = try await http.download(
                from: remoteURL,
                maximumByteCount: maximumByteCount + Int64(AXC_ATTACHMENT_TAG_SIZE)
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
            where error.code == Int32(AXC_ERROR_BUFFER_TOO_SMALL.rawValue)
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

    func uploadGate(for account: BareJID) -> AttachmentUploadGate {
        if let gate = uploadGates[account] {
            return gate
        }
        let gate = AttachmentUploadGate()
        uploadGates[account] = gate
        return gate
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

    func shouldAutomaticallyDownload(_ attachment: AttachmentSnapshot) -> Bool {
        guard attachment.canDecrypt else { return false }
        if attachment.plainByteCount >= 0 {
            return attachment.plainByteCount <= Self.automaticDownloadLimit
        }
        if attachment.cipherByteCount >= 0 {
            return attachment.cipherByteCount
                <= Self.automaticDownloadLimit + Int64(AXC_ATTACHMENT_TAG_SIZE)
        }
        return true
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
        while name.utf8.count > Int(AXC_MESSAGE_ATTACHMENT_NAME_MAX) {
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

private actor AttachmentUploadGate {
    private var isAcquired = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func acquire() async {
        guard isAcquired else {
            isAcquired = true
            return
        }
        await withCheckedContinuation { continuation in
            waiters.append(continuation)
        }
    }

    func release() {
        guard !waiters.isEmpty else {
            isAcquired = false
            return
        }
        waiters.removeFirst().resume()
    }
// swiftlint:disable:next file_length
}
