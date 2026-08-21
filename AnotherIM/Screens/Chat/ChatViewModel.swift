import AnotherXMPPC
import Foundation
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

@MainActor
// swiftlint:disable:next type_body_length
final class ChatViewModel: ObservableObject {
    @Published private(set) var messages: [MessageSnapshot] = []
    @Published private(set) var items: [ChatScreenItem] = []
    @Published private(set) var omemoDialog: OMEMODialogSnapshot?
    @Published private(set) var omemoIdentities: [OMEMOIdentitySnapshot] = []
    @Published private(set) var omemoOwnIdentityBlockers: [OMEMOIdentitySnapshot] = []
    @Published private(set) var dialogPolicyOverride: OMEMODialogPolicyOverride?
    @Published private(set) var isInitialLoading = false
    @Published private(set) var isLoadingOlder = false
    @Published private(set) var isOMEMOSynchronizing = false
    @Published private(set) var isOMEMOWorking = false
    @Published private(set) var hasMore = false
    @Published private(set) var canSend = false
    @Published private(set) var canCall = false
    @Published private(set) var pendingAttachments: [MessageAttachmentDraft] = []
    @Published private(set) var isPreparingAttachments = false
    @Published private(set) var isSendingMessage = false
    @Published private(set) var busyAttachmentIDs = Set<String>()
    @Published private(set) var attachmentStates: [String: AttachmentPresentationState] = [:]
    @Published private(set) var messageContentVersions: [String: UInt64] = [:]
    @Published private(set) var subtitle = L10n.Chat.Status.inactive
    @Published private(set) var lastError: String?

    let owner: BareJID
    let chat: ChatSummarySnapshot

    private let appEnv: AppEnvironment
    private let attachmentService: AttachmentService?
    private let pageSize = 50
    private var accountOnline = false
    private var cursor: MessageCursor?
    private var eventsTask: Task<Void, Never>?
    private var attachmentEventsTask: Task<Void, Never>?
    private var attachmentRefreshTask: Task<Void, Never>?
    private var omemoIdentityRefreshTask: Task<Void, Never>?
    private var omemoSyncTask: Task<Void, Never>?
    private var omemoSyncGeneration: UInt64 = 0
    private var omemoControlTask: Task<Void, Never>?
    private var typingTask: Task<Void, Never>?
    private var lastMarkedReadTimelineKey: MessageTimelineKey?
    private var loggedEncryptionInvariantIDs = Set<String>()
    private var pendingDraftLocalID: String?
    private var attachmentStageGeneration: UInt64 = 0
    private var isActive = false

    init(appEnv: AppEnvironment, owner: BareJID, chat: ChatSummarySnapshot) {
        self.appEnv = appEnv
        self.owner = owner
        self.chat = chat
        attachmentService = try? appEnv.attachmentService()
    }

    deinit {
        eventsTask?.cancel()
        attachmentEventsTask?.cancel()
        attachmentRefreshTask?.cancel()
        omemoIdentityRefreshTask?.cancel()
        omemoSyncTask?.cancel()
        omemoControlTask?.cancel()
        typingTask?.cancel()
    }

    var title: String {
        chat.peerJID == owner ? L10n.ChatsList.savedMessages : chat.title
    }

    var supportsOMEMO: Bool {
        chat.peerJID.localpart != nil
    }

    var attachmentLimit: Int {
        switch omemoDialog?.status {
        case .readyOMEMO1:
            return 1

        case .readyOMEMO2:
            return Int(AXC_ATTACHMENT_PUBLIC_MAX)

        default:
            return 0
        }
    }

    var allowsAttachmentCaption: Bool {
        omemoDialog?.status == .readyOMEMO2
    }

    var canAttach: Bool {
        attachmentService != nil
            && canSend
            && !isPreparingAttachments
            && !isSendingMessage
            && pendingAttachments.count < attachmentLimit
    }

    var omemoHeaderIconName: String {
        isOMEMOSessionReady ? "lock.fill" : "lock.open"
    }

    var showsOMEMOStatusSurface: Bool {
        guard supportsOMEMO else { return false }
        guard !showsOMEMOSyncProgress else { return true }
        guard let status = omemoDialog?.status else { return true }

        switch status {
        case .readyOMEMO1, .readyOMEMO2:
            return false

        default:
            return true
        }
    }

    var showsOMEMOSyncProgress: Bool {
        isOMEMOSynchronizing && (omemoDialog?.needsSynchronization ?? true)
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
            if let attachmentService {
                let attachmentEvents = await attachmentService.events()
                attachmentEventsTask = Task { [weak self] in
                    for await event in attachmentEvents {
                        guard !Task.isCancelled else { return }
                        await self?.handleAttachmentEvent(event)
                    }
                }
            }
            loadInitial(runtime: runtime)
            if supportsOMEMO {
                await refreshOMEMO(runtime: runtime, synchronizeIfNeeded: accountOnline)
            } else {
                updateCanSend()
            }
        } catch {
            setError(error, operation: "start")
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
        attachmentEventsTask?.cancel()
        attachmentEventsTask = nil
        attachmentRefreshTask?.cancel()
        attachmentRefreshTask = nil
        omemoIdentityRefreshTask?.cancel()
        omemoIdentityRefreshTask = nil
        cancelOMEMOSynchronization()
        omemoControlTask?.cancel()
        omemoControlTask = nil
        isOMEMOWorking = false

        let abandonedAttachments = pendingAttachments
        let abandonedLocalID = pendingDraftLocalID
        pendingAttachments = []
        pendingDraftLocalID = nil
        isPreparingAttachments = false
        if !isSendingMessage, !abandonedAttachments.isEmpty, let attachmentService {
            Task {
                await attachmentService.discardSend(
                    localID: abandonedLocalID,
                    attachments: abandonedAttachments,
                    account: owner
                )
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
                setError(error, operation: "messages.loadOlder")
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
            guard attachmentLimit >= attachments.count, let localID = pendingDraftLocalID else {
                lastError = L10n.Chat.Attachments.Error.limit(attachmentLimit)
                return false
            }
            guard allowsAttachmentCaption || body.isEmpty else {
                lastError = L10n.Chat.Attachments.Error.legacyCaptionUnsupported
                return false
            }
            guard attachmentService != nil else {
                lastError = XMPPError.from(code: AXC_STATUS_NOT_INITIALIZED).localizedDescription
                return false
            }
            pendingDraftLocalID = localID
        }
        guard let runtime = try? appEnv.xmppRuntime() else { return false }

        isSendingMessage = true
        lastError = nil
        defer { isSendingMessage = false }

        do {
            if !attachments.isEmpty, let localID = pendingDraftLocalID, let attachmentService {
                pendingAttachments = try await attachmentService.send(
                    body: body.isEmpty ? nil : body,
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
            setError(error, operation: "message.send")
            return false
        }
    }

    func addPhotoAttachments(_ items: [PhotosPickerItem]) async {
        guard let attachmentService else {
            lastError = XMPPError.from(code: AXC_STATUS_NOT_INITIALIZED).localizedDescription
            return
        }
        await addAttachments(items) { item in
            guard let imported = try await item.loadTransferable(type: PhotoAttachmentImport.self) else {
                throw CocoaError(.fileReadUnknown)
            }
            let type = item.supportedContentTypes.first {
                $0.conforms(to: .image) || $0.conforms(to: .movie)
            }
            let mediaType = type?.preferredMIMEType
            let fileExtension = type?.preferredFilenameExtension ?? "bin"
            return try await attachmentService.stageData(
                imported.data,
                name: "attachment." + fileExtension,
                mediaType: mediaType,
                account: owner
            )
        }
    }

    func addFileAttachments(_ urls: [URL]) async {
        guard let attachmentService else {
            lastError = XMPPError.from(code: AXC_STATUS_NOT_INITIALIZED).localizedDescription
            return
        }
        await addAttachments(urls) { url in
            try await attachmentService.stageFile(url, contentType: nil, account: owner)
        }
    }

    func removePendingAttachment(_ attachment: MessageAttachmentDraft) {
        guard !isPreparingAttachments, !isSendingMessage else { return }
        guard pendingAttachments.contains(attachment) else { return }
        isPreparingAttachments = true
        Task {
            defer { isPreparingAttachments = false }
            do {
                let completed = try await restorePendingSendForEditing()
                guard !completed else { return }
                guard let index = pendingAttachments.firstIndex(where: { $0.id == attachment.id }) else {
                    return
                }
                let removed = pendingAttachments.remove(at: index)
                if pendingAttachments.isEmpty {
                    pendingDraftLocalID = nil
                }
                await attachmentService?.discard(removed, account: owner)
            } catch {
                setError(error, operation: "attachment.remove")
            }
        }
    }

    func reportAttachmentPickerError(_ error: any Error) {
        let cocoaError = error as? CocoaError
        guard cocoaError?.code != .userCancelled else { return }
        setError(error, operation: "attachment.picker")
    }

    func attachmentContent(_ attachment: AttachmentSnapshot) async -> AttachmentContent? {
        guard let attachmentService else {
            lastError = XMPPError.from(code: AXC_STATUS_NOT_INITIALIZED).localizedDescription
            return nil
        }
        guard busyAttachmentIDs.insert(attachment.attachmentID).inserted else { return nil }
        invalidateMessage(containing: attachment.attachmentID)
        defer {
            busyAttachmentIDs.remove(attachment.attachmentID)
            invalidateMessage(containing: attachment.attachmentID)
        }
        do {
            return try await attachmentService.content(for: attachment, account: owner)
        } catch {
            setError(error, operation: "attachment.open")
            return nil
        }
    }

    func retry(_ message: MessageSnapshot) {
        guard canRetry(message), canSend else { return }
        guard let runtime = try? appEnv.xmppRuntime() else { return }

        Task {
            do {
                _ = try await runtime.retryMessage(message.localID, account: owner)
            } catch {
                setError(error, operation: "message.retry")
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
                setError(error, operation: "message.fallback")
            }
        }
    }

    func synchronizeOMEMO() {
        guard supportsOMEMO, accountOnline, omemoSyncTask == nil else { return }
        guard let runtime = try? appEnv.xmppRuntime() else { return }
        omemoSyncGeneration &+= 1
        let syncGeneration = omemoSyncGeneration
        isOMEMOSynchronizing = true
        updateCanSend()

        omemoSyncTask = Task { [weak self] in
            guard let self else { return }
            defer {
                if omemoSyncGeneration == syncGeneration {
                    omemoSyncTask = nil
                    isOMEMOSynchronizing = false
                    updateCanSend()
                }
            }
            do {
                guard let clientID = await runtime.clientID(for: owner) else {
                    throw XMPPError.from(code: AXC_STATUS_NOT_FOUND)
                }
                let operationID = try await runtime.syncOMEMO(for: chat.peerJID, account: owner)
                _ = try await runtime.waitForCompletion(operationID, clientID: clientID)
                await refreshOMEMO(runtime: runtime, synchronizeIfNeeded: false)
            } catch is CancellationError {
                return
            } catch {
                setError(error, operation: "omemo.sync")
            }
        }
    }

    func setDialogPolicy(_ policy: OMEMOPolicy?) {
        guard supportsOMEMO, omemoControlTask == nil else { return }
        guard let runtime = try? appEnv.xmppRuntime() else { return }
        isOMEMOWorking = true
        updateCanSend()

        omemoControlTask = Task { [weak self] in
            guard let self else { return }
            defer {
                omemoControlTask = nil
                isOMEMOWorking = false
                updateCanSend()
            }
            do {
                guard let clientID = await runtime.clientID(for: owner) else {
                    throw XMPPError.from(code: AXC_STATUS_NOT_FOUND)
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
            } catch is CancellationError {
                return
            } catch {
                setError(error, operation: "omemo.policy")
            }
        }
    }

    func setTrust(_ trust: OMEMOTrust, for identity: OMEMOIdentitySnapshot) {
        guard supportsOMEMO, omemoControlTask == nil else { return }
        guard let runtime = try? appEnv.xmppRuntime() else { return }
        isOMEMOWorking = true
        updateCanSend()

        omemoControlTask = Task { [weak self] in
            guard let self else { return }
            defer {
                omemoControlTask = nil
                isOMEMOWorking = false
                updateCanSend()
            }
            do {
                guard let clientID = await runtime.clientID(for: owner) else {
                    throw XMPPError.from(code: AXC_STATUS_NOT_FOUND)
                }
                let operationID = try await runtime.setOMEMOTrust(
                    trust,
                    identity: identity,
                    account: owner
                )
                _ = try await runtime.waitForCompletion(operationID, clientID: clientID)
                await refreshOMEMO(runtime: runtime, synchronizeIfNeeded: accountOnline)
            } catch is CancellationError {
                return
            } catch {
                setError(error, operation: "omemo.trust")
            }
        }
    }

    func resetOMEMOSessions() {
        guard supportsOMEMO, omemoControlTask == nil else { return }
        guard let runtime = try? appEnv.xmppRuntime() else { return }
        cancelOMEMOSynchronization()
        isOMEMOWorking = true
        updateCanSend()

        omemoControlTask = Task { [weak self] in
            guard let self else { return }
            defer {
                omemoControlTask = nil
                isOMEMOWorking = false
                updateCanSend()
            }
            do {
                guard let clientID = await runtime.clientID(for: owner) else {
                    throw XMPPError.from(code: AXC_STATUS_NOT_FOUND)
                }
                let operationID = try await runtime.resetOMEMOSessions(
                    for: chat.peerJID,
                    account: owner
                )
                _ = try await runtime.waitForCompletion(operationID, clientID: clientID)
                await refreshOMEMO(runtime: runtime, synchronizeIfNeeded: false)
            } catch is CancellationError {
                return
            } catch {
                setError(error, operation: "omemo.reset")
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
                setError(error, operation: "messages.loadInitial")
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
            guard supportsOMEMO else { return }
            await refreshOMEMO(runtime: runtime, synchronizeIfNeeded: accountOnline)

        case .omemoDialogChanged(let snapshot):
            guard supportsOMEMO else { return }
            if snapshot.jid == chat.peerJID {
                applyOMEMODialog(snapshot)
            } else if snapshot.jid == owner {
                await refreshOMEMO(runtime: runtime, synchronizeIfNeeded: false)
            }

        case .omemoIdentitiesChanged(let jid, let identities):
            guard supportsOMEMO else { return }
            if jid == chat.peerJID {
                omemoIdentityRefreshTask?.cancel()
                omemoIdentityRefreshTask = nil
                omemoIdentities = identities
            } else if jid == owner {
                applyOwnTrustBlockers(identities)
            }

        case .omemoIdentityChanged(let change):
            guard supportsOMEMO else { return }
            if change.identity.jid == chat.peerJID {
                scheduleOMEMOIdentityRefresh(runtime: runtime)
            } else if change.identity.jid == owner {
                await refreshOMEMO(runtime: runtime, synchronizeIfNeeded: false)
            }

        case .omemoSyncStarted(let sync):
            guard supportsOMEMO, sync.jid == chat.peerJID else { return }
            guard sync.revision >= (omemoDialog?.revision ?? 0) else { return }
            guard omemoDialog?.needsSynchronization != false else { return }
            isOMEMOSynchronizing = true
            updateCanSend()

        case .omemoSyncFinished(let sync):
            guard supportsOMEMO, sync.jid == chat.peerJID else { return }
            cancelOMEMOSynchronization()
            await refreshOMEMO(runtime: runtime, synchronizeIfNeeded: false)

        case .omemoSyncFailed(let sync, let error):
            guard supportsOMEMO, sync == nil || sync?.jid == chat.peerJID else { return }
            cancelOMEMOSynchronization()
            await refreshOMEMO(runtime: runtime, synchronizeIfNeeded: false)
            lastError = omemoDialog?.lastError
                ?? (error.code == Int32(AXC_STATUS_OK.rawValue) ? L10n.Omemo.Sync.error : error.localizedDescription)

        case .messagePageLoaded(let page):
            guard page.dialogJID == chat.peerJID else { return }
            merge(page.items)
            cursor = page.before
            hasMore = page.hasMore
            isInitialLoading = false
            isLoadingOlder = false

        case .messageChanged(let change):
            guard change.dialogJID == chat.peerJID else { return }
            if change.localID == pendingDraftLocalID {
                pendingAttachments = []
                pendingDraftLocalID = nil
            }
            _ = try? await runtime.loadMessageDetail(change.localID, account: owner)

        case .messageDetailLoaded(let detail):
            guard detail.message.dialogJID == chat.peerJID else { return }
            merge([detail.message])

        case .messageSemantic(let semantic):
            guard semantic.dialogJID == chat.peerJID else { return }
            handle(semantic)

        case .messageSyncFailed(let sync, let error):
            guard sync?.dialogJID == nil || sync?.dialogJID == chat.peerJID else { return }
            setError(error, operation: "messages.sync")
            isInitialLoading = false
            isLoadingOlder = false

        default:
            break
        }
    }

    func refreshOMEMO(runtime: XMPPRuntime, synchronizeIfNeeded: Bool) async {
        guard supportsOMEMO else {
            updateCanSend()
            return
        }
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
            if snapshot.trustBlockingOwnDeviceCount > 0 {
                let ownIdentities = try await runtime.omemoIdentitySnapshots(
                    for: owner,
                    account: owner
                )
                applyOwnTrustBlockers(ownIdentities)
            } else {
                omemoOwnIdentityBlockers = []
            }
            dialogPolicyOverride = try await runtime.omemoDialogPolicyOverride(
                for: chat.peerJID,
                account: owner
            )

            if synchronizeIfNeeded, snapshot.needsSynchronization, !isOMEMOSynchronizing {
                synchronizeOMEMO()
            }
        } catch {
            updateCanSend()
            setError(error, operation: "omemo.snapshot")
        }
    }

    func scheduleOMEMOIdentityRefresh(runtime: XMPPRuntime) {
        omemoIdentityRefreshTask?.cancel()
        omemoIdentityRefreshTask = Task { [weak self] in
            guard let self else { return }
            await Task.yield()
            guard !Task.isCancelled else { return }
            let identities = try? await runtime.omemoIdentitySnapshots(
                for: chat.peerJID,
                account: owner
            )
            guard !Task.isCancelled, let identities else { return }
            omemoIdentities = identities
            omemoIdentityRefreshTask = nil
        }
    }

    func applyOwnTrustBlockers(_ identities: [OMEMOIdentitySnapshot]) {
        guard
            let snapshot = omemoDialog,
            snapshot.trustBlockingOwnDeviceCount > 0,
            snapshot.effectiveProtocol != .none
        else {
            omemoOwnIdentityBlockers = []
            return
        }

        omemoOwnIdentityBlockers = identities.filter { identity in
            identity.protocol == snapshot.effectiveProtocol
                && !identity.currentDevice
                && identity.trust == .unknown
        }
    }

    func updateCanSend() {
        canCall = accountOnline && supportsOMEMO && chat.peerJID != owner
        canSend = accountOnline
            && supportsOMEMO
            && !isOMEMOWorking
            && omemoDialog?.permitsSending == true
    }

    func applyOMEMODialog(_ snapshot: OMEMODialogSnapshot) {
        omemoDialog = snapshot

        if !snapshot.needsSynchronization {
            cancelOMEMOSynchronization()
        }

        updateCanSend()
    }

    func cancelOMEMOSynchronization() {
        omemoSyncGeneration &+= 1
        omemoSyncTask?.cancel()
        omemoSyncTask = nil
        isOMEMOSynchronizing = false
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
        refreshAttachmentStates()
    }

    func addAttachments<Item>(
        _ items: [Item],
        using stager: @MainActor (Item) async throws -> MessageAttachmentDraft
    ) async {
        guard canAttach, !items.isEmpty else { return }
        do {
            _ = try await restorePendingSendForEditing()
        } catch {
            setError(error, operation: "attachment.restore")
            return
        }
        let availableCount = attachmentLimit - pendingAttachments.count
        guard availableCount > 0 else { return }
        _ = ensurePendingDraftLocalID()
        let generation = attachmentStageGeneration
        isPreparingAttachments = true

        var staged: [MessageAttachmentDraft] = []
        do {
            for item in items.prefix(availableCount) {
                try staged.append(await stager(item))
            }
        } catch {
            if let attachmentService {
                await attachmentService.discard(staged, account: owner)
            }
            finishAttachmentStaging(generation: generation, error: error)
            return
        }

        guard isActive, generation == attachmentStageGeneration else {
            if let attachmentService {
                await attachmentService.discard(staged, account: owner)
            }
            return
        }
        pendingAttachments.append(contentsOf: staged)
        isPreparingAttachments = false
    }

    func handleAttachmentEvent(_ event: AttachmentServiceEvent) {
        guard event.account == owner else { return }
        applyAttachmentState(event.state, attachmentID: event.attachmentID)
    }

    func refreshAttachmentStates() {
        guard let attachmentService else { return }
        let attachments = messages.flatMap(\.attachments)
        let validIDs = Set(attachments.map(\.attachmentID))
        attachmentStates = attachmentStates.filter { validIDs.contains($0.key) }
        let validMessageIDs = Set(messages.map(\.localID))
        messageContentVersions = messageContentVersions.filter {
            validMessageIDs.contains($0.key)
        }
        attachmentRefreshTask?.cancel()
        attachmentRefreshTask = Task { [weak self] in
            guard let self else { return }
            for attachment in attachments {
                let state = await attachmentService.presentation(for: attachment, account: owner)
                guard !Task.isCancelled else { return }
                self.applyAttachmentState(state, attachmentID: attachment.attachmentID)
            }
        }
    }

    func applyAttachmentState(
        _ state: AttachmentPresentationState,
        attachmentID: String
    ) {
        guard attachmentStates[attachmentID] != state else { return }
        var updatedStates = attachmentStates
        updatedStates[attachmentID] = state
        attachmentStates = updatedStates
        invalidateMessage(containing: attachmentID)
    }

    func invalidateMessage(containing attachmentID: String) {
        for message in messages where message.attachments.contains(where: {
            $0.attachmentID == attachmentID
        }) {
            var updatedVersions = messageContentVersions
            updatedVersions[message.localID, default: 0] &+= 1
            messageContentVersions = updatedVersions
        }
    }

    func restorePendingSendForEditing() async throws -> Bool {
        guard
            let localID = pendingDraftLocalID,
            !pendingAttachments.isEmpty,
            let attachmentService
        else {
            return false
        }

        switch try await attachmentService.cancelSend(localID: localID, account: owner) {
        case .absent:
            return false

        case .completed:
            pendingAttachments = []
            pendingDraftLocalID = nil
            return true

        case .restored(let restored):
            pendingAttachments = restored
            return false
        }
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
        setError(error, operation: "attachment.stage")
    }

    func setError(_ error: any Error, operation: String) {
        lastError = error.localizedDescription
        appEnv.logChatError(
            operation: operation,
            owner: owner,
            dialog: chat.peerJID,
            error: error
        )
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
        guard supportsOMEMO, !isOMEMOWorking else { return false }
        guard let status = omemoDialog?.status else { return false }

        switch status {
        case .readyOMEMO1, .readyOMEMO2:
            return true

        default:
            return false
        }
    }
}
