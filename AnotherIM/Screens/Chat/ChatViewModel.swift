import AnotherXMPPC
import Foundation
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class ChatViewModel: ObservableObject {
    @Published private(set) var messages: [MessageSnapshot] = []
    @Published private(set) var items: [ChatScreenItem] = []
    @Published private(set) var omemoDialog: OMEMODialogSnapshot?
    @Published private(set) var omemoIdentities: [OMEMOIdentitySnapshot] = []
    @Published private(set) var dialogPolicyOverride: OMEMODialogPolicyOverride?
    @Published private(set) var isInitialLoading = false
    @Published private(set) var isLoadingOlder = false
    @Published private(set) var isOMEMOSynchronizing = false
    @Published private(set) var isOMEMOWorking = false
    @Published private(set) var hasMore = false
    @Published private(set) var canSend = false
    @Published private(set) var pendingAttachments: [MessageAttachmentDraft] = []
    @Published private(set) var isPreparingAttachments = false
    @Published private(set) var isSendingMessage = false
    @Published private(set) var busyAttachmentIDs = Set<String>()
    @Published private(set) var subtitle = L10n.Chat.Status.inactive
    @Published private(set) var lastError: String?

    let owner: BareJID
    let chat: ChatSummarySnapshot

    private let appEnv: AppEnvironment
    private let attachmentDraftStore: AttachmentDraftStore
    private let pageSize = 50
    private var accountOnline = false
    private var cursor: MessageCursor?
    private var eventsTask: Task<Void, Never>?
    private var typingTask: Task<Void, Never>?
    private var lastMarkedReadTimelineKey: MessageTimelineKey?
    private var loggedEncryptionInvariantIDs = Set<String>()
    private var pendingDraftLocalID: String?
    private var attachmentStageGeneration: UInt64 = 0
    private var isActive = false
    private var materializedAttachmentURLs = Set<URL>()

    init(appEnv: AppEnvironment, owner: BareJID, chat: ChatSummarySnapshot) {
        self.appEnv = appEnv
        self.owner = owner
        self.chat = chat
        attachmentDraftStore = appEnv.attachmentDraftStore()
    }

    deinit {
        eventsTask?.cancel()
        typingTask?.cancel()
    }

    var title: String {
        chat.title
    }

    var attachmentLimit: Int {
        switch omemoDialog?.status {
        case .readyOMEMO1:
            return 1

        case .readyOMEMO2:
            return Int(AXC_MESSAGE_ATTACHMENT_MAX)

        default:
            return 0
        }
    }

    var allowsAttachmentCaption: Bool {
        omemoDialog?.status == .readyOMEMO2
    }

    var canAttach: Bool {
        canSend
            && !isPreparingAttachments
            && !isSendingMessage
            && pendingAttachments.count < attachmentLimit
    }

    var omemoHeaderIconName: String {
        isOMEMOSessionReady ? "lock.fill" : "lock.open"
    }

    var showsOMEMOStatusSurface: Bool {
        guard !isOMEMOSynchronizing else { return true }
        guard let status = omemoDialog?.status else { return true }

        switch status {
        case .readyOMEMO1, .readyOMEMO2:
            return false

        default:
            return true
        }
    }

    func start() async {
        isActive = true
        guard eventsTask == nil else { return }

        do {
            let runtime = try appEnv.xmppRuntime()
            accountOnline = await runtime.state(for: owner).permitsOnlineActions
            let events = await runtime.events()
            eventsTask = Task { [weak self] in
                for await event in events {
                    guard !Task.isCancelled else { return }
                    await self?.handle(event, runtime: runtime)
                }
            }
            loadInitial(runtime: runtime)
            await refreshOMEMO(runtime: runtime, synchronizeIfNeeded: accountOnline)
        } catch {
            lastError = error.localizedDescription
        }
    }

    func clearLastError() {
        lastError = nil
    }

    func stop() {
        isActive = false
        attachmentStageGeneration &+= 1
        typingTask?.cancel()
        typingTask = nil
        eventsTask?.cancel()
        eventsTask = nil
        removeMaterializedAttachments()

        let abandonedAttachments = pendingAttachments
        pendingAttachments = []
        pendingDraftLocalID = nil
        isPreparingAttachments = false
        if !isSendingMessage, !abandonedAttachments.isEmpty {
            Task {
                await attachmentDraftStore.discardDrafts(abandonedAttachments)
            }
        }

        guard canSend, let runtime = try? appEnv.xmppRuntime() else { return }
        Task {
            _ = try? await runtime.sendChatState(.inactive, to: chat.peerJID, account: owner)
        }
    }

    func loadOlder() {
        guard hasMore, !isLoadingOlder else { return }
        guard let runtime = try? appEnv.xmppRuntime() else { return }
        isLoadingOlder = true
        lastError = nil

        Task {
            do {
                _ = try await runtime.loadMessagePage(
                    for: chat.peerJID,
                    before: cursor,
                    limit: pageSize,
                    account: owner
                )
            } catch {
                isLoadingOlder = false
                lastError = error.localizedDescription
            }
        }
    }

    func sendMessage(_ text: String) async -> Bool {
        let body = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let attachments = pendingAttachments
        guard !body.isEmpty || !attachments.isEmpty else { return false }
        guard !isPreparingAttachments, !isSendingMessage else { return false }
        guard canSend else {
            lastError = attachments.isEmpty
                ? L10n.Omemo.Sync.unavailable
                : L10n.Chat.Attachments.Error.encryptionRequired
            return false
        }
        if !attachments.isEmpty {
            guard attachmentLimit > 0 else {
                lastError = L10n.Chat.Attachments.Error.encryptionRequired
                return false
            }
            guard attachmentLimit >= attachments.count else {
                lastError = L10n.Chat.Attachments.Error.limit(attachmentLimit)
                return false
            }
            guard allowsAttachmentCaption || body.isEmpty else {
                lastError = L10n.Chat.Attachments.Error.legacyCaptionUnsupported
                return false
            }
            guard pendingDraftLocalID != nil else {
                lastError = XMPPError.from(code: AXC_ERROR_INTERNAL).localizedDescription
                return false
            }
        }
        guard let runtime = try? appEnv.xmppRuntime() else { return false }

        let localID = pendingDraftLocalID
        isSendingMessage = true
        lastError = nil
        defer { isSendingMessage = false }
        var markedSubmitted = false

        do {
            if let localID, !attachments.isEmpty {
                try await attachmentDraftStore.markSubmitted(localID: localID, account: owner)
                markedSubmitted = true
                _ = try await runtime.sendDraft(
                    body.isEmpty ? nil : body,
                    attachments: attachments,
                    localID: localID,
                    to: chat.peerJID,
                    account: owner
                )
            } else {
                _ = try await runtime.sendText(body, to: chat.peerJID, account: owner)
            }
            pendingAttachments = []
            pendingDraftLocalID = nil
            typingTask?.cancel()
            typingTask = nil
            _ = try? await runtime.sendChatState(.inactive, to: chat.peerJID, account: owner)
            return true
        } catch {
            if markedSubmitted, let localID {
                try? await attachmentDraftStore.markUnsubmitted(localID: localID, account: owner)
            }
            if !isActive, !attachments.isEmpty {
                await attachmentDraftStore.discardDrafts(attachments)
            }
            lastError = error.localizedDescription
            return false
        }
    }

    func addPhotoAttachments(_ items: [PhotosPickerItem]) async {
        await addAttachments(items) { (item: PhotosPickerItem, localID: String) in
            guard let imported = try await item.loadTransferable(type: PhotoAttachmentImport.self) else {
                throw CocoaError(.fileReadUnknown)
            }
            defer {
                try? FileManager.default.removeItem(at: imported.url.deletingLastPathComponent())
            }
            let contentType = item.supportedContentTypes.first {
                $0.conforms(to: UTType.image) || $0.conforms(to: UTType.movie)
            }
            return try await attachmentDraftStore.stageImportedFile(
                imported.url,
                contentType: contentType,
                localID: localID,
                account: owner
            )
        }
    }

    func addFileAttachments(_ urls: [URL]) async {
        await addAttachments(urls) { (url: URL, localID: String) in
            try await attachmentDraftStore.stageFile(url, localID: localID, account: owner)
        }
    }

    func removePendingAttachment(_ attachment: MessageAttachmentDraft) {
        guard !isPreparingAttachments, !isSendingMessage else { return }
        guard let index = pendingAttachments.firstIndex(of: attachment) else { return }
        pendingAttachments.remove(at: index)
        if pendingAttachments.isEmpty {
            pendingDraftLocalID = nil
        }
        Task {
            await attachmentDraftStore.discardDraft(attachment)
        }
    }

    func reportAttachmentPickerError(_ error: any Error) {
        let cocoaError = error as? CocoaError
        guard cocoaError?.code != .userCancelled else { return }
        lastError = error.localizedDescription
    }

    func activateAttachment(_ attachment: AttachmentSnapshot) async -> URL? {
        if attachment.localAvailable {
            return await materializeAttachment(attachment)
        }
        guard attachment.remoteAvailable else {
            lastError = L10n.Chat.Attachments.Error.unavailable
            return nil
        }
        await downloadAttachment(attachment)
        return nil
    }

    func materializeAttachment(_ attachment: AttachmentSnapshot) async -> URL? {
        guard attachment.localAvailable else { return nil }
        guard busyAttachmentIDs.insert(attachment.attachmentID).inserted else { return nil }
        defer { busyAttachmentIDs.remove(attachment.attachmentID) }

        do {
            let runtime = try appEnv.xmppRuntime()
            guard let clientID = await runtime.clientID(for: owner) else {
                throw XMPPError.from(code: AXC_ERROR_NOT_FOUND)
            }
            let destinationURL = try attachmentMaterializationURL(attachment)
            do {
                let operationID = try await runtime.exportAttachment(
                    attachment.attachmentID,
                    to: destinationURL,
                    account: owner
                )
                _ = try await runtime.waitForCompletion(operationID, clientID: clientID)
                materializedAttachmentURLs.insert(destinationURL)
                return destinationURL
            } catch {
                try? FileManager.default.removeItem(at: destinationURL.deletingLastPathComponent())
                throw error
            }
        } catch {
            lastError = error.localizedDescription
            return nil
        }
    }

    func downloadAttachment(_ attachment: AttachmentSnapshot) async {
        guard attachment.remoteAvailable else {
            lastError = L10n.Chat.Attachments.Error.unavailable
            return
        }
        guard busyAttachmentIDs.insert(attachment.attachmentID).inserted else { return }
        defer { busyAttachmentIDs.remove(attachment.attachmentID) }

        do {
            let runtime = try appEnv.xmppRuntime()
            guard let clientID = await runtime.clientID(for: owner) else {
                throw XMPPError.from(code: AXC_ERROR_NOT_FOUND)
            }
            let operationID = try await runtime.downloadAttachment(
                attachment.attachmentID,
                account: owner
            )
            _ = try await runtime.waitForCompletion(operationID, clientID: clientID)
        } catch {
            lastError = error.localizedDescription
        }
    }

    func retry(_ message: MessageSnapshot) {
        guard canRetry(message), canSend else { return }
        guard let runtime = try? appEnv.xmppRuntime() else { return }

        Task {
            do {
                _ = try await runtime.retryMessage(message.localID, account: owner)
            } catch {
                lastError = error.localizedDescription
            }
        }
    }

    func fallbackToPlaintext(_ message: MessageSnapshot) {
        guard allowsPlaintextFallback(message), accountOnline else { return }
        guard let runtime = try? appEnv.xmppRuntime() else { return }

        Task {
            do {
                _ = try await runtime.fallbackOMEMOMessageToPlaintext(
                    message.localID,
                    account: owner
                )
            } catch {
                lastError = error.localizedDescription
            }
        }
    }

    func synchronizeOMEMO() {
        guard accountOnline, !isOMEMOSynchronizing else { return }
        guard let runtime = try? appEnv.xmppRuntime() else { return }
        isOMEMOSynchronizing = true
        updateCanSend()

        Task {
            do {
                guard let clientID = await runtime.clientID(for: owner) else {
                    throw XMPPError.from(code: AXC_ERROR_NOT_FOUND)
                }
                let operationID = try await runtime.syncOMEMO(for: chat.peerJID, account: owner)
                _ = try await runtime.waitForCompletion(operationID, clientID: clientID)
            } catch {
                isOMEMOSynchronizing = false
                updateCanSend()
                lastError = error.localizedDescription
            }
        }
    }

    func setDialogPolicy(_ policy: OMEMOPolicy?) {
        guard !isOMEMOWorking else { return }
        guard let runtime = try? appEnv.xmppRuntime() else { return }
        isOMEMOWorking = true
        updateCanSend()

        Task {
            defer {
                isOMEMOWorking = false
                updateCanSend()
            }
            do {
                guard let clientID = await runtime.clientID(for: owner) else {
                    throw XMPPError.from(code: AXC_ERROR_NOT_FOUND)
                }
                let operationID: XMPPOperationID
                if let policy {
                    operationID = try await runtime.setOMEMODialogPolicy(
                        policy,
                        for: chat.peerJID,
                        account: owner
                    )
                } else {
                    operationID = try await runtime.clearOMEMODialogPolicy(
                        for: chat.peerJID,
                        account: owner
                    )
                }
                _ = try await runtime.waitForCompletion(operationID, clientID: clientID)
                await refreshOMEMO(runtime: runtime, synchronizeIfNeeded: accountOnline)
            } catch {
                lastError = error.localizedDescription
            }
        }
    }

    func setTrust(_ trust: OMEMOTrust, for identity: OMEMOIdentitySnapshot) {
        guard !isOMEMOWorking else { return }
        guard let runtime = try? appEnv.xmppRuntime() else { return }
        isOMEMOWorking = true
        updateCanSend()

        Task {
            defer {
                isOMEMOWorking = false
                updateCanSend()
            }
            do {
                guard let clientID = await runtime.clientID(for: owner) else {
                    throw XMPPError.from(code: AXC_ERROR_NOT_FOUND)
                }
                let operationID = try await runtime.setOMEMOTrust(
                    trust,
                    identity: identity,
                    account: owner
                )
                _ = try await runtime.waitForCompletion(operationID, clientID: clientID)
                await refreshOMEMO(runtime: runtime, synchronizeIfNeeded: accountOnline)
            } catch {
                lastError = error.localizedDescription
            }
        }
    }

    func resetOMEMOSessions() {
        guard !isOMEMOWorking else { return }
        guard let runtime = try? appEnv.xmppRuntime() else { return }
        isOMEMOWorking = true
        updateCanSend()

        Task {
            defer {
                isOMEMOWorking = false
                updateCanSend()
            }
            do {
                guard let clientID = await runtime.clientID(for: owner) else {
                    throw XMPPError.from(code: AXC_ERROR_NOT_FOUND)
                }
                let operationID = try await runtime.resetOMEMOSessions(
                    for: chat.peerJID,
                    account: owner
                )
                _ = try await runtime.waitForCompletion(operationID, clientID: clientID)
                await refreshOMEMO(runtime: runtime, synchronizeIfNeeded: accountOnline)
            } catch {
                lastError = error.localizedDescription
            }
        }
    }

    func canRetry(_ message: MessageSnapshot) -> Bool {
        message.permitsPlaintextRetry
    }

    func allowsPlaintextFallback(_ message: MessageSnapshot) -> Bool {
        message.permitsOMEMOPlaintextFallback(
            effectivePolicy: omemoDialog?.effectivePolicy
        )
    }

    func markVisibleMessagesRead(
        from topID: ChatScreenItem.ID?,
        through bottomID: ChatScreenItem.ID?
    ) {
        guard
            let message = ChatScreenLayout.latestVisibleInboundMessage(
                in: items,
                from: topID,
                through: bottomID
            )
        else {
            return
        }
        if let lastMarkedReadTimelineKey {
            guard lastMarkedReadTimelineKey < message.timelineKey else { return }
        }
        guard let runtime = try? appEnv.xmppRuntime() else { return }

        let previousTimelineKey = lastMarkedReadTimelineKey
        lastMarkedReadTimelineKey = message.timelineKey
        Task {
            do {
                _ = try await runtime.markReadThrough(message.localID, account: owner)
            } catch {
                guard lastMarkedReadTimelineKey == message.timelineKey else { return }
                lastMarkedReadTimelineKey = previousTimelineKey
            }
        }
    }

    func inputChanged(_ text: String) {
        typingTask?.cancel()
        typingTask = nil
        guard canSend, let runtime = try? appEnv.xmppRuntime() else { return }

        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            Task {
                _ = try? await runtime.sendChatState(.inactive, to: chat.peerJID, account: owner)
            }
            return
        }

        Task {
            _ = try? await runtime.sendChatState(.composing, to: chat.peerJID, account: owner)
        }
        typingTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled, let self else { return }
            _ = try? await runtime.sendChatState(.paused, to: self.chat.peerJID, account: self.owner)
        }
    }
}

private extension ChatViewModel {
    func loadInitial(runtime: XMPPRuntime) {
        isInitialLoading = true
        lastError = nil

        Task {
            do {
                _ = try await runtime.loadMessagePage(
                    for: chat.peerJID,
                    limit: pageSize,
                    account: owner
                )
            } catch {
                isInitialLoading = false
                lastError = error.localizedDescription
            }
        }
    }

    func handle(_ event: XMPPEvent, runtime: XMPPRuntime) async {
        guard event.account == owner else { return }

        switch event.kind {
        case .sessionReady, .mamInitialReady, .initialSyncComplete:
            accountOnline = true
            await refreshOMEMO(runtime: runtime, synchronizeIfNeeded: true)

        case .disconnected, .saslFailed, .streamManagementFailed, .streamManagementResumeFailed:
            accountOnline = false
            updateCanSend()

        case .lifecycleChanged:
            accountOnline = await runtime.state(for: owner).permitsOnlineActions
            if accountOnline {
                await refreshOMEMO(runtime: runtime, synchronizeIfNeeded: true)
            } else {
                updateCanSend()
            }

        case .omemoSelfReady, .omemoDialogsInvalidated:
            await refreshOMEMO(runtime: runtime, synchronizeIfNeeded: accountOnline)

        case .omemoDialogChanged(let snapshot):
            guard snapshot.jid == chat.peerJID else { return }
            applyOMEMODialog(snapshot)

        case .omemoIdentitiesChanged(let jid, let identities):
            guard jid == chat.peerJID else { return }
            omemoIdentities = identities

        case .omemoIdentityChanged(let change):
            guard change.identity.jid == chat.peerJID else { return }
            let identities = try? await runtime.omemoIdentitySnapshots(
                for: chat.peerJID,
                account: owner
            )
            if let identities {
                omemoIdentities = identities
            }

        case .omemoSyncStarted(let sync):
            guard sync.jid == chat.peerJID else { return }
            isOMEMOSynchronizing = true
            updateCanSend()

        case .omemoSyncFinished(let sync):
            guard sync.jid == chat.peerJID else { return }
            isOMEMOSynchronizing = false
            await refreshOMEMO(runtime: runtime, synchronizeIfNeeded: false)

        case .omemoSyncFailed(let sync, let error):
            guard sync == nil || sync?.jid == chat.peerJID else { return }
            isOMEMOSynchronizing = false
            await refreshOMEMO(runtime: runtime, synchronizeIfNeeded: false)
            lastError = omemoDialog?.lastError
                ?? (error.code == AXC_OK.rawValue ? L10n.Omemo.Sync.error : error.localizedDescription)

        case .messagePageLoaded(let page):
            guard page.dialogJID == chat.peerJID else { return }
            merge(page.items)
            cursor = page.before
            hasMore = page.hasMore
            isInitialLoading = false
            isLoadingOlder = false

        case .messageChanged(let change):
            guard change.dialogJID == chat.peerJID else { return }
            _ = try? await runtime.loadMessageDetail(change.localID, account: owner)

        case .messageDetailLoaded(let message):
            guard message.dialogJID == chat.peerJID else { return }
            merge([message])

        case .messageSemantic(let semantic):
            guard semantic.dialogJID == chat.peerJID else { return }
            handle(semantic)

        case .messageSyncFailed(let sync, let error):
            guard sync?.dialogJID == nil || sync?.dialogJID == chat.peerJID else { return }
            lastError = error.localizedDescription
            isInitialLoading = false
            isLoadingOlder = false

        default:
            break
        }
    }

    func refreshOMEMO(runtime: XMPPRuntime, synchronizeIfNeeded: Bool) async {
        do {
            let snapshot = try await runtime.omemoDialogSnapshot(
                for: chat.peerJID,
                account: owner
            )
            applyOMEMODialog(snapshot)
            omemoIdentities = try await runtime.omemoIdentitySnapshots(
                for: chat.peerJID,
                account: owner
            )
            dialogPolicyOverride = try await runtime.omemoDialogPolicyOverride(
                for: chat.peerJID,
                account: owner
            )

            if synchronizeIfNeeded, snapshot.needsSynchronization, !isOMEMOSynchronizing {
                synchronizeOMEMO()
            }
        } catch {
            updateCanSend()
            lastError = error.localizedDescription
        }
    }

    func updateCanSend() {
        canSend = accountOnline
            && !isOMEMOSynchronizing
            && !isOMEMOWorking
            && (omemoDialog?.permitsSending ?? false)
    }

    func applyOMEMODialog(_ snapshot: OMEMODialogSnapshot) {
        omemoDialog = snapshot

        if !snapshot.needsSynchronization {
            isOMEMOSynchronizing = false
        }

        updateCanSend()
    }

    func handle(_ semantic: MessageSemantic) {
        guard semantic.direction == .inbound else { return }
        guard semantic.source == .direct else { return }

        switch semantic.kind {
        case .active:
            subtitle = L10n.Chat.Status.active

        case .composing:
            subtitle = L10n.Chat.Status.composing

        case .paused, .inactive, .gone:
            subtitle = L10n.Chat.Status.inactive

        default:
            break
        }
    }

    func merge(_ incoming: [MessageSnapshot]) {
        logEncryptionInvariants(in: incoming)
        messages = mergeMessageSnapshots(messages, with: incoming)
        items = ChatScreenLayout.buildItems(messages)
    }

    func addAttachments<Item>(
        _ items: [Item],
        using stager: @MainActor (Item, String) async throws -> MessageAttachmentDraft
    ) async {
        guard canAttach, !items.isEmpty else { return }
        let availableCount = attachmentLimit - pendingAttachments.count
        let localID = ensurePendingDraftLocalID()
        let generation = attachmentStageGeneration
        isPreparingAttachments = true

        var staged: [MessageAttachmentDraft] = []
        do {
            for item in items.prefix(availableCount) {
                staged.append(try await stager(item, localID))
            }
        } catch {
            await attachmentDraftStore.discardDrafts(staged)
            finishAttachmentStaging(generation: generation, error: error)
            return
        }

        guard isActive, generation == attachmentStageGeneration else {
            await attachmentDraftStore.discardDrafts(staged)
            return
        }
        pendingAttachments.append(contentsOf: staged)
        isPreparingAttachments = false
    }

    func ensurePendingDraftLocalID() -> String {
        if let pendingDraftLocalID {
            return pendingDraftLocalID
        }
        let localID = UUID().uuidString.lowercased()
        pendingDraftLocalID = localID
        return localID
    }

    func finishAttachmentStaging(generation: UInt64, error: any Error) {
        guard generation == attachmentStageGeneration else { return }
        isPreparingAttachments = false
        if pendingAttachments.isEmpty {
            pendingDraftLocalID = nil
        }
        lastError = error.localizedDescription
    }

    func logEncryptionInvariants(in incoming: [MessageSnapshot]) {
        for message in incoming
            where message.encryption == .notForThisDevice && message.body != nil
        {
            guard loggedEncryptionInvariantIDs.insert(message.localID).inserted else { continue }
            appEnv.logChatEncryptionInvariant(owner: owner, message: message)
        }
    }

    var isOMEMOSessionReady: Bool {
        guard !isOMEMOSynchronizing, !isOMEMOWorking else { return false }
        guard let status = omemoDialog?.status else { return false }

        switch status {
        case .readyOMEMO1, .readyOMEMO2:
            return true

        default:
            return false
        }
    }
}

private extension ChatViewModel {
    func attachmentMaterializationURL(_ attachment: AttachmentSnapshot) throws -> URL {
        let directoryURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("attachment-preview", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(
            at: directoryURL,
            withIntermediateDirectories: true,
            attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication]
        )
        return directoryURL.appendingPathComponent(safeAttachmentName(attachment), isDirectory: false)
    }

    func safeAttachmentName(_ attachment: AttachmentSnapshot) -> String {
        let rawName = attachment.name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let fallback = attachment.attachmentID + ".bin"
        let name = rawName.isEmpty ? fallback : rawName
        let component = URL(fileURLWithPath: name).lastPathComponent
        let sanitized = component.replacingOccurrences(of: ":", with: "_")
        return sanitized.isEmpty ? fallback : sanitized
    }

    func removeMaterializedAttachments() {
        let directories = Set(materializedAttachmentURLs.map { $0.deletingLastPathComponent() })
        materializedAttachmentURLs.removeAll()
        for directoryURL in directories {
            try? FileManager.default.removeItem(at: directoryURL)
        }
    }
}
