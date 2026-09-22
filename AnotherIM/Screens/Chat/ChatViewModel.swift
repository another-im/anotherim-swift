import AnotherXMPPC
import Foundation
import SwiftUI

struct ChatReplyJumpRequest: Equatable {
    let localID: String
    let token: UInt64
}

private enum ChatReactionMutation {
    case add(String)
    case remove(String)

    var reaction: String {
        switch self {
        case .add(let reaction), .remove(let reaction):
            return reaction
        }
    }
}

@MainActor
// swiftlint:disable:next type_body_length
final class ChatViewModel: ObservableObject {
    @Published private(set) var messages: [MessageSnapshot] = []
    @Published private(set) var items: [ChatScreenItem] = []
    @Published private(set) var omemoDialog: OMEMODialogSnapshot?
    @Published private(set) var isInitialLoading = false
    @Published private(set) var isLoadingOlder = false
    @Published private(set) var isOMEMOSynchronizing = false
    @Published private(set) var hasMore = false
    @Published private(set) var canSend = false
    @Published private(set) var canCall = false
    @Published private(set) var pendingAttachments: [MessageAttachmentDraft] = []
    @Published private(set) var pendingAttachmentSends: [AttachmentSendPresentation] = []
    @Published private(set) var isPreparingAttachments = false
    @Published private(set) var isSendingMessage = false
    @Published private(set) var busyAttachmentIDs = Set<String>()
    @Published private(set) var attachmentStates: [String: AttachmentPresentationState] = [:]
    @Published private(set) var messageContentVersions: [String: UInt64] = [:]
    @Published private(set) var subtitle = String(localized: .chatStatusInactive)
    @Published private(set) var peerDisplayName: String?
    @Published private(set) var isBlocked = false
    @Published private(set) var lastError: String?
    @Published private(set) var replyJumpRequest: ChatReplyJumpRequest?
    @Published private(set) var pendingReactionRemovals: [String: Set<String>] = [:]

    let owner: BareJID
    let chat: ChatSummarySnapshot

    private let appEnv: AppEnvironment
    private let attachmentService: AttachmentService?
    private let pageSize = 50
    private var accountOnline = false
    private var cursor: MessageCursor?
    private var localHasMore = false
    private var archiveHasMoreBefore: Bool?
    private var didLoadInitialLocalPage = false
    private var isArchiveLoading = false
    private var initialArchiveFetchAttempted = false
    private var isLatestRefreshLoading = false
    private var needsLatestRefresh = false
    private var eventsTask: Task<Void, Never>?
    private var attachmentEventsTask: Task<Void, Never>?
    private var attachmentSendEventsTask: Task<Void, Never>?
    private var attachmentRefreshTask: Task<Void, Never>?
    private var omemoSyncTask: Task<Void, Never>?
    private var omemoSyncGeneration: UInt64 = 0
    private var typingTask: Task<Void, Never>?
    private var lastMarkedReadTimelineKey: MessageTimelineKey?
    private var peerRosterName: String?
    private var peerNickName: String?
    private var peerNickRefreshRequested = false
    private var loggedEncryptionInvariantIDs = Set<String>()
    private var attachmentSendTask: Task<Void, Never>?
    private var attachmentStageGeneration: UInt64 = 0
    private var replyTargetCache: [String: MessageSnapshot] = [:]
    private var loadingReplyTargetIDs = Set<String>()
    private var pendingReplyJumpID: String?
    private var pendingReplyJumpCursor: MessageCursor?
    private var nextReplyJumpToken: UInt64 = 0
    private var reactingMessageIDs = Set<String>()
    private var pendingReactionMutations: [String: [ChatReactionMutation]] = [:]
    private var isActive = false

    init(
        appEnv: AppEnvironment,
        owner: BareJID,
        chat: ChatSummarySnapshot,
        displayName: String? = nil
    ) {
        self.appEnv = appEnv
        self.owner = owner
        self.chat = chat
        peerDisplayName = displayName
        attachmentService = try? appEnv.attachmentService()
    }

    deinit {
        eventsTask?.cancel()
        attachmentEventsTask?.cancel()
        attachmentSendEventsTask?.cancel()
        attachmentRefreshTask?.cancel()
        omemoSyncTask?.cancel()
        typingTask?.cancel()
    }

    var title: String {
        if chat.peerJID == owner {
            return String(localized: .chatsListSelfNotes)
        }
        return peerDisplayName ?? chat.title
    }

    var supportsOMEMO: Bool {
        chat.peerJID.localpart != nil
    }

    var attachmentLimit: Int {
        8
    }

    var canAttach: Bool {
        attachmentService != nil
            && accountOnline
            && supportsOMEMO
            && !isBlocked
            && !isPreparingAttachments
            && !isSendingMessage
            && pendingAttachments.count < attachmentLimit
    }

    var showsOMEMOStatusSurface: Bool {
        guard supportsOMEMO else { return false }
        guard let status = omemoDialog?.status else { return true }

        switch status {
        case .readyOMEMO1, .readyOMEMO2:
            return false

        case .fetchingBundles:
            return omemoDialog?.readinessActive == true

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
            if let attachmentService {
                let attachmentEvents = await attachmentService.events()
                attachmentEventsTask = Task { [weak self] in
                    for await event in attachmentEvents {
                        guard !Task.isCancelled else { return }
                        self?.handleAttachmentEvent(event)
                    }
                }
                let sendEvents = await attachmentService.sendEvents()
                await refreshPendingAttachmentSends()
                attachmentSendEventsTask = Task { [weak self] in
                    for await event in sendEvents {
                        guard !Task.isCancelled else { return }
                        self?.handleAttachmentSendEvent(event)
                    }
                }
            }
            await refreshPeerDisplayName(runtime: runtime)
            await refreshBlocking(runtime: runtime)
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
        attachmentSendEventsTask?.cancel()
        attachmentSendEventsTask = nil
        attachmentRefreshTask?.cancel()
        attachmentRefreshTask = nil
        cancelOMEMOSynchronization()
        pendingReplyJumpID = nil
        pendingReplyJumpCursor = nil
        replyJumpRequest = nil

        let abandonedAttachments = pendingAttachments
        pendingAttachments = []
        isPreparingAttachments = false
        if !isSendingMessage, !abandonedAttachments.isEmpty, let attachmentService {
            Task {
                await attachmentService.discard(abandonedAttachments, account: owner)
            }
        }

        guard appEnv.privacySettings.typingStatus else { return }
        guard canSend, let runtime = try? appEnv.xmppRuntime() else { return }
        Task {
            _ = try? await runtime.sendChatState(.inactive, to: chat.peerJID, account: owner)
        }
    }

    func loadOlder() {
        guard hasMore, !isLoadingOlder else { return }
        guard !isInitialLoading, !isLatestRefreshLoading else { return }
        guard let runtime = try? appEnv.xmppRuntime() else { return }
        lastError = nil

        if localHasMore {
            isLoadingOlder = true
            loadOlderLocalPage(runtime: runtime)
            return
        }

        guard accountOnline, archiveHasMoreBefore != false else { return }
        isLoadingOlder = true
        fetchOlderArchive(runtime: runtime)
    }

    func sendMessage(_ text: String) async -> Bool {
        let body = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let attachments = pendingAttachments
        guard !body.isEmpty || !attachments.isEmpty else { return false }
        guard !isPreparingAttachments, !isSendingMessage else { return false }
        guard canSend else {
            if isBlocked {
                lastError = String(localized: "Chat.Error.blocked")
            } else {
                lastError = attachments.isEmpty
                    ? String(localized: .omemoSyncSetupFailed)
                    : String(localized: .chatAttachmentsErrorEncryptionRequired)
            }
            return false
        }
        guard attachments.count <= attachmentLimit else {
            reportAttachmentLimitReached()
            return false
        }
        guard attachments.isEmpty || attachmentService != nil else {
            lastError = XMPPError.from(code: AXC_STATUS_NOT_INITIALIZED).localizedDescription
            return false
        }
        guard let runtime = try? appEnv.xmppRuntime() else { return false }

        isSendingMessage = true
        lastError = nil
        defer { isSendingMessage = false }

        var textSent = false
        var queuedAttachments: [(localID: String, attachment: MessageAttachmentDraft)] = []
        do {
            if !body.isEmpty {
                _ = try await runtime.sendText(body, to: chat.peerJID, account: owner)
                textSent = true
                typingTask?.cancel()
                typingTask = nil
                if appEnv.privacySettings.typingStatus {
                    _ = try? await runtime.sendChatState(.inactive, to: chat.peerJID, account: owner)
                }
            }

            if let attachmentService {
                for attachment in attachments {
                    let localID = UUID().uuidString.lowercased()
                    try await attachmentService.persistSend(
                        body: nil,
                        attachments: [attachment],
                        localID: localID,
                        to: chat.peerJID,
                        account: owner
                    )
                    queuedAttachments.append((localID: localID, attachment: attachment))
                }
            }

            await refreshPendingAttachmentSends()
            removeQueuedAttachments(queuedAttachments)
            scheduleAttachmentSends(queuedAttachments)
            return true
        } catch {
            await refreshPendingAttachmentSends()
            removeQueuedAttachments(queuedAttachments)
            scheduleAttachmentSends(queuedAttachments)
            if !isActive, let attachmentService {
                let queuedIDs = Set(queuedAttachments.map { $0.attachment.id })
                let abandoned = attachments.filter { !queuedIDs.contains($0.id) }
                await attachmentService.discard(abandoned, account: owner)
            }
            setError(error, operation: "message.send")
            return textSent || !queuedAttachments.isEmpty
        }
    }

    func addSelectedAttachments(_ items: [ChatAttachmentSelection]) async {
        guard let attachmentService else {
            lastError = XMPPError.from(code: AXC_STATUS_NOT_INITIALIZED).localizedDescription
            return
        }
        defer {
            for item in items {
                guard case .file(let url, temporary: true) = item else { continue }
                try? FileManager.default.removeItem(at: url)
            }
        }
        await addAttachments(items) { item in
            switch item {
            case .photo(let localIdentifier):
                let imported = try await PhotoAttachmentImport.load(localIdentifier)
                defer { imported.remove() }
                return try await attachmentService.stageFile(
                    imported.url,
                    contentType: nil,
                    account: owner
                )

            case .file(let url, _):
                return try await attachmentService.stageFile(url, contentType: nil, account: owner)
            }
        }
    }

    func removePendingAttachment(_ attachment: MessageAttachmentDraft) {
        guard !isPreparingAttachments, !isSendingMessage else { return }
        guard let index = pendingAttachments.firstIndex(where: { $0.id == attachment.id }) else {
            return
        }
        let removed = pendingAttachments.remove(at: index)
        Task {
            await attachmentService?.discard(removed, account: owner)
        }
    }

    func reportAttachmentPickerError(_ error: any Error) {
        let cocoaError = error as? CocoaError
        guard cocoaError?.code != .userCancelled else { return }
        setError(error, operation: "attachment.picker")
    }

    func reportAttachmentLimitReached() {
        lastError = String(localized: .chatAttachmentsErrorLimit(Int32(attachmentLimit)))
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

    func retryAttachmentSend(_ send: AttachmentSendPresentation) {
        guard
            send.phase == .failed,
            send.dialogJID == chat.peerJID,
            canSend,
            let attachmentService
        else {
            return
        }

        Task {
            do {
                try await attachmentService.retrySend(localID: send.localID, account: owner)
            } catch is CancellationError {
                return
            } catch {
                setError(error, operation: "attachment.retry")
            }
        }
    }

    func edit(_ message: MessageSnapshot, body: String) async -> Bool {
        let editedBody = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard canEdit(message), !editedBody.isEmpty else { return false }
        guard editedBody != (message.body ?? "") else { return true }
        guard let runtime = try? appEnv.xmppRuntime() else { return false }

        do {
            _ = try await runtime.editMessage(
                message.localID,
                body: editedBody,
                account: owner
            )
            return true
        } catch {
            setError(error, operation: "message.edit")
            return false
        }
    }

    func reply(_ message: MessageSnapshot, body: String) async -> Bool {
        let replyBody = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard canReply(message), !replyBody.isEmpty else { return false }
        guard let runtime = try? appEnv.xmppRuntime() else { return false }

        do {
            _ = try await runtime.replyMessage(
                to: message.localID,
                body: replyBody,
                account: owner
            )
            typingTask?.cancel()
            typingTask = nil
            if appEnv.privacySettings.typingStatus {
                _ = try? await runtime.sendChatState(.inactive, to: chat.peerJID, account: owner)
            }
            return true
        } catch {
            setError(error, operation: "message.reply")
            return false
        }
    }

    func addReaction(_ reaction: String, on message: MessageSnapshot) {
        enqueueReaction(.add(reaction), on: message)
    }

    func removeReaction(_ reaction: String, on message: MessageSnapshot) {
        enqueueReaction(.remove(reaction), on: message)
    }

    private func enqueueReaction(_ mutation: ChatReactionMutation, on message: MessageSnapshot) {
        guard canReact(message), !mutation.reaction.isEmpty else { return }
        guard let runtime = try? appEnv.xmppRuntime() else { return }

        if case .remove(let reaction) = mutation {
            setReactionRemovalPending(true, reaction: reaction, messageID: message.localID)
        }
        pendingReactionMutations[message.localID, default: []].append(mutation)
        guard reactingMessageIDs.insert(message.localID).inserted else { return }

        Task {
            defer {
                pendingReactionMutations[message.localID] = nil
                _ = reactingMessageIDs.remove(message.localID)
            }

            do {
                while true {
                    guard
                        var mutations = pendingReactionMutations[message.localID],
                        !mutations.isEmpty
                    else {
                        break
                    }

                    let mutation = mutations.removeFirst()
                    pendingReactionMutations[message.localID] = mutations

                    let currentMessage = try await runtime.messageDetailSnapshot(
                        message.localID,
                        account: owner
                    )
                    guard canReact(currentMessage) else {
                        pendingReactionMutations[message.localID] = nil
                        clearPendingReactionRemovals(for: message.localID)
                        return
                    }

                    var reactions = Set(
                        currentMessage.reactions
                            .filter { reaction in reaction.reactedByMe }
                            .map(\.reaction)
                    )
                    let changed: Bool
                    switch mutation {
                    case .add(let reaction):
                        changed = reactions.insert(reaction).inserted

                    case .remove(let reaction):
                        changed = reactions.remove(reaction) != nil
                    }
                    guard changed else {
                        if case .remove(let reaction) = mutation {
                            setReactionRemovalPending(
                                false,
                                reaction: reaction,
                                messageID: message.localID
                            )
                        }
                        continue
                    }

                    _ = try await runtime.setReactions(
                        reactions.sorted(),
                        for: message.localID,
                        account: owner
                    )
                    _ = try await runtime.loadMessageDetail(message.localID, account: owner)
                }
            } catch {
                pendingReactionMutations[message.localID] = nil
                clearPendingReactionRemovals(for: message.localID)
                setError(error, operation: "message.reaction")
            }
        }
    }

    private func setReactionRemovalPending(
        _ isPending: Bool,
        reaction: String,
        messageID: String
    ) {
        var reactions = pendingReactionRemovals[messageID] ?? []
        let changed: Bool
        if isPending {
            changed = reactions.insert(reaction).inserted
        } else {
            changed = reactions.remove(reaction) != nil
        }
        guard changed else { return }

        var pending = pendingReactionRemovals
        pending[messageID] = reactions.isEmpty ? nil : reactions
        pendingReactionRemovals = pending
        invalidateMessageContent(messageID)
    }

    private func clearPendingReactionRemovals(for messageID: String) {
        guard pendingReactionRemovals[messageID] != nil else { return }
        var pending = pendingReactionRemovals
        pending[messageID] = nil
        pendingReactionRemovals = pending
        invalidateMessageContent(messageID)
    }

    private func reconcilePendingReactionRemovals(in incoming: [MessageSnapshot]) {
        for message in incoming {
            guard let pending = pendingReactionRemovals[message.localID] else { continue }
            let ownReactions = Set(
                message.reactions
                    .filter { reaction in reaction.reactedByMe }
                    .map(\.reaction)
            )
            let remaining = pending.intersection(ownReactions)
            guard remaining != pending else { continue }

            var updated = pendingReactionRemovals
            updated[message.localID] = remaining.isEmpty ? nil : remaining
            pendingReactionRemovals = updated
            invalidateMessageContent(message.localID)
        }
    }

    private func invalidateMessageContent(_ localID: String) {
        var updatedVersions = messageContentVersions
        updatedVersions[localID, default: 0] &+= 1
        messageContentVersions = updatedVersions
    }

    func jumpToReplyTarget(_ message: MessageSnapshot) {
        guard let targetLocalID = message.replyLocalID else { return }
        pendingReplyJumpID = targetLocalID
        pendingReplyJumpCursor = nil
        continuePendingReplyJump()
    }

    func replyTarget(for message: MessageSnapshot) -> MessageSnapshot? {
        guard let targetLocalID = message.replyLocalID else { return nil }
        return messages.first(where: { $0.localID == targetLocalID })
            ?? replyTargetCache[targetLocalID]
    }

    func retract(_ message: MessageSnapshot) {
        guard canRetract(message) else { return }
        guard let runtime = try? appEnv.xmppRuntime() else { return }

        Task {
            do {
                _ = try await runtime.retractMessage(message.localID, account: owner)
            } catch {
                setError(error, operation: "message.retract")
            }
        }
    }

    func fallbackToPlaintext(_ message: MessageSnapshot) {
        guard allowsPlaintextFallback(message), accountOnline, !isBlocked else { return }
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

    func canRetry(_ message: MessageSnapshot) -> Bool {
        !message.retracted && message.permitsRetry
    }

    func canReply(_ message: MessageSnapshot) -> Bool {
        guard canSend else { return false }
        switch message.kind {
        case .chat, .normal:
            return true

        case .groupchat, .headline, .error, .unknown:
            return false
        }
    }

    func canReact(_ message: MessageSnapshot) -> Bool {
        guard canSend, !message.retracted else { return false }
        switch message.kind {
        case .chat, .normal:
            return true

        case .groupchat, .headline, .error, .unknown:
            return false
        }
    }

    func canEdit(_ message: MessageSnapshot) -> Bool {
        guard canSend else { return false }
        guard
            message.direction == .outbound,
            message.kind == .chat,
            !message.retracted,
            message.attachments.isEmpty,
            let body = message.body
        else {
            return false
        }
        return !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func canRetract(_ message: MessageSnapshot) -> Bool {
        guard accountOnline, !isBlocked else { return false }
        return message.direction == .outbound && !message.retracted
    }

    func allowsPlaintextFallback(_ message: MessageSnapshot) -> Bool {
        guard !message.retracted else { return false }
        return message.permitsOMEMOPlaintextFallback(
            effectivePolicy: omemoDialog?.effectivePolicy
        )
    }

    func markVisibleMessagesRead(
        from topID: ChatScreenItem.ID?,
        through bottomID: ChatScreenItem.ID?
    ) {
        guard !isBlocked else { return }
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
        guard appEnv.privacySettings.typingStatus else { return }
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
        didLoadInitialLocalPage = false
        isInitialLoading = true
        lastError = nil
        loadLatestLocalPage(runtime: runtime, operation: "messages.loadInitial")
    }

    // swiftlint:disable:next cyclomatic_complexity
    func handle(_ event: XMPPEvent, runtime: XMPPRuntime) async {
        guard event.account == owner else { return }

        switch event.kind {
        case .sessionReady(let resumed):
            accountOnline = true
            updateHistoryAvailability()
            fetchInitialArchiveIfNeeded(runtime: runtime)
            await refreshPeerDisplayName(runtime: runtime)
            await refreshOMEMO(runtime: runtime, synchronizeIfNeeded: !resumed)

        case .initialSyncComplete:
            accountOnline = true
            updateHistoryAvailability()
            fetchInitialArchiveIfNeeded(runtime: runtime)
            requestLatestRefresh(runtime: runtime)
            await refreshPeerDisplayName(runtime: runtime)
            await refreshOMEMO(runtime: runtime, synchronizeIfNeeded: true)

        case .disconnected, .saslFailed:
            accountOnline = false
            initialArchiveFetchAttempted = false
            updateHistoryAvailability()
            updateCanSend()

        case .lifecycleChanged:
            accountOnline = await runtime.state(for: owner).permitsOnlineActions
            updateHistoryAvailability()
            if accountOnline {
                fetchInitialArchiveIfNeeded(runtime: runtime)
            }
            updateCanSend()

        case .rosterChanged(let snapshot):
            applyRosterDisplayName(snapshot)
            if peerRosterName == nil {
                await refreshPeerDisplayName(runtime: runtime)
            }

        case .blockingChanged:
            await refreshBlocking(runtime: runtime)

        case .nickChanged(let snapshot) where snapshot.jid == chat.peerJID:
            peerNickName = normalizedDisplayName(snapshot.value)
            if peerRosterName == nil {
                if let peerNickName {
                    peerDisplayName = peerNickName
                } else {
                    await refreshPeerDisplayName(runtime: runtime)
                }
            }

        case .vCardChanged(let jid, let snapshot) where jid == chat.peerJID:
            if peerRosterName == nil, peerNickName == nil {
                peerDisplayName = normalizedDisplayName(snapshot?.fullName)
                    ?? normalizedDisplayName(snapshot?.nickname)
                    ?? chat.title
            }

        case .omemoDialogChanged(let snapshot):
            guard supportsOMEMO else { return }
            if snapshot.jid == chat.peerJID {
                applyOMEMODialog(snapshot)
            } else if snapshot.jid == owner {
                await refreshOMEMO(runtime: runtime, synchronizeIfNeeded: false)
            }

        case .omemoIdentitiesChanged(let jid, _):
            guard supportsOMEMO, jid == chat.peerJID || jid == owner else { return }
            await refreshOMEMO(runtime: runtime, synchronizeIfNeeded: false)

        case .omemoSyncStarted(let sync):
            guard supportsOMEMO, sync.jid == chat.peerJID else { return }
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
            lastError = error.code == Int32(AXC_STATUS_OK.rawValue)
                ? String(localized: .omemoSyncError)
                : error.localizedDescription

        case .messageHistoryCleared:
            resetClearedHistory()

        case .messagePageLoaded(let page):
            guard page.dialogJID == chat.peerJID else { return }
            handleMessagePage(page, runtime: runtime)

        case .messageChanged(let change):
            guard change.dialogJID == chat.peerJID else { return }
            _ = try? await runtime.loadMessageDetail(change.localID, account: owner)

        case .messageDetailLoaded(let detail):
            guard detail.message.dialogJID == chat.peerJID else { return }
            merge([detail.message])

        case .messageChatState(let dialogJID, let state):
            guard dialogJID == chat.peerJID else { return }
            handle(state)

        case .messageSyncFinished(let sync):
            if sync.dialogJID == nil {
                requestLatestRefresh(runtime: runtime)
                return
            }
            guard sync.dialogJID == chat.peerJID else { return }
            archiveHasMoreBefore = sync.hasMoreBefore
            updateHistoryAvailability()
            if isArchiveLoading {
                isArchiveLoading = false
                if isInitialLoading {
                    loadLatestLocalPage(runtime: runtime, operation: "messages.archiveInitial")
                } else if isLoadingOlder {
                    loadOlderLocalPage(runtime: runtime)
                }
            } else {
                requestLatestRefresh(runtime: runtime)
            }

        case .messageSyncFailed(let sync, let error):
            guard sync?.dialogJID == chat.peerJID else { return }
            isArchiveLoading = false
            if error.code == Int32(AXC_STATUS_UNSUPPORTED.rawValue) {
                archiveHasMoreBefore = false
            } else if messages.isEmpty {
                initialArchiveFetchAttempted = false
            }
            updateHistoryAvailability()
            isInitialLoading = false
            isLoadingOlder = false
            pendingReplyJumpID = nil
            pendingReplyJumpCursor = nil
            drainLatestRefreshIfNeeded(runtime: runtime)
            setError(error, operation: "messages.sync")

        default:
            break
        }
    }

    func handleMessagePage(_ page: MessagePage, runtime: XMPPRuntime) {
        if isInitialLoading {
            didLoadInitialLocalPage = true
            merge(page.items)
            if let before = page.before {
                cursor = before
            }
            localHasMore = page.hasMore
            updateHistoryAvailability()
            if page.items.isEmpty {
                fetchInitialArchiveIfNeeded(runtime: runtime)
                if isArchiveLoading {
                    return
                }
            }
            isInitialLoading = false
            drainLatestRefreshIfNeeded(runtime: runtime)
            schedulePendingReplyJumpContinuation()
            return
        }

        if isLoadingOlder {
            merge(page.items)
            if let before = page.before {
                cursor = before
            }
            localHasMore = page.hasMore
            updateHistoryAvailability()
            isLoadingOlder = false
            drainLatestRefreshIfNeeded(runtime: runtime)
            schedulePendingReplyJumpContinuation()
            return
        }

        if isLatestRefreshLoading {
            let shouldInitializePagination = cursor == nil
            merge(page.items)
            if shouldInitializePagination, let before = page.before {
                cursor = before
                localHasMore = page.hasMore
                updateHistoryAvailability()
            }
            isLatestRefreshLoading = false
            drainLatestRefreshIfNeeded(runtime: runtime)
            schedulePendingReplyJumpContinuation()
            return
        }

        merge(page.items)
        schedulePendingReplyJumpContinuation()
    }

    func resetClearedHistory() {
        messages = []
        cursor = nil
        localHasMore = false
        archiveHasMoreBefore = false
        didLoadInitialLocalPage = true
        initialArchiveFetchAttempted = true
        isInitialLoading = false
        isLoadingOlder = false
        isArchiveLoading = false
        isLatestRefreshLoading = false
        needsLatestRefresh = false
        lastMarkedReadTimelineKey = nil
        attachmentStates = [:]
        busyAttachmentIDs = []
        messageContentVersions = [:]
        loggedEncryptionInvariantIDs = []
        replyTargetCache = [:]
        loadingReplyTargetIDs = []
        pendingReplyJumpID = nil
        pendingReplyJumpCursor = nil
        replyJumpRequest = nil
        pendingReactionRemovals = [:]
        rebuildItems()
        updateHistoryAvailability()
    }

    func loadLatestLocalPage(runtime: XMPPRuntime, operation: String) {
        Task {
            do {
                _ = try await runtime.loadMessagePage(
                    for: chat.peerJID,
                    limit: pageSize,
                    account: owner
                )
            } catch {
                isInitialLoading = false
                isLatestRefreshLoading = false
                drainLatestRefreshIfNeeded(runtime: runtime)
                setError(error, operation: operation)
            }
        }
    }

    func loadOlderLocalPage(runtime: XMPPRuntime) {
        let before = cursor
        Task {
            do {
                _ = try await runtime.loadMessagePage(
                    for: chat.peerJID,
                    before: before,
                    limit: pageSize,
                    account: owner
                )
            } catch {
                isLoadingOlder = false
                pendingReplyJumpID = nil
                pendingReplyJumpCursor = nil
                drainLatestRefreshIfNeeded(runtime: runtime)
                setError(error, operation: "messages.loadOlder")
            }
        }
    }

    func fetchInitialArchiveIfNeeded(runtime: XMPPRuntime) {
        guard isActive, didLoadInitialLocalPage, messages.isEmpty else { return }
        guard accountOnline, archiveHasMoreBefore != false else { return }
        guard !isArchiveLoading, !initialArchiveFetchAttempted else { return }

        initialArchiveFetchAttempted = true
        isInitialLoading = true
        isArchiveLoading = true
        fetchOlderArchive(runtime: runtime)
    }

    func fetchOlderArchive(runtime: XMPPRuntime) {
        isArchiveLoading = true
        let limit = UInt32(clamping: pageSize)
        Task {
            do {
                _ = try await runtime.fetchOlderMessages(
                    for: chat.peerJID,
                    limit: limit,
                    account: owner
                )
            } catch {
                isArchiveLoading = false
                isInitialLoading = false
                isLoadingOlder = false
                if
                    let xmppError = error as? XMPPError,
                    xmppError.code == Int32(AXC_STATUS_UNSUPPORTED.rawValue)
                {
                    archiveHasMoreBefore = false
                } else if messages.isEmpty {
                    initialArchiveFetchAttempted = false
                }
                updateHistoryAvailability()
                drainLatestRefreshIfNeeded(runtime: runtime)
                setError(error, operation: "messages.archiveOlder")
            }
        }
    }

    func requestLatestRefresh(runtime: XMPPRuntime) {
        guard isActive else { return }
        if isInitialLoading || isLoadingOlder || isArchiveLoading || isLatestRefreshLoading {
            needsLatestRefresh = true
            return
        }

        needsLatestRefresh = false
        isLatestRefreshLoading = true
        loadLatestLocalPage(runtime: runtime, operation: "messages.refresh")
    }

    func drainLatestRefreshIfNeeded(runtime: XMPPRuntime) {
        guard needsLatestRefresh else { return }
        needsLatestRefresh = false
        requestLatestRefresh(runtime: runtime)
    }

    func updateHistoryAvailability() {
        hasMore = localHasMore || (accountOnline && archiveHasMoreBefore != false)
    }

    func refreshPeerDisplayName(runtime: XMPPRuntime) async {
        guard chat.peerJID != owner else { return }

        let roster = try? await runtime.rosterSnapshot(for: owner)
        peerRosterName = rosterDisplayName(runtimeSnapshot: roster)
        if let peerRosterName {
            peerDisplayName = peerRosterName
            return
        }

        let nick = try? await runtime.nickSnapshot(for: chat.peerJID, account: owner)
        peerNickName = normalizedDisplayName(nick?.value)
        if let peerNickName {
            peerDisplayName = peerNickName
            return
        }

        if
            accountOnline,
            !peerNickRefreshRequested,
            (try? await runtime.fetchNick(chat.peerJID, account: owner)) != nil
        {
            peerNickRefreshRequested = true
        }

        let vCard = try? await runtime.vCardSnapshot(for: chat.peerJID, account: owner)
        peerDisplayName = normalizedDisplayName(vCard?.fullName)
            ?? normalizedDisplayName(vCard?.nickname)
            ?? peerDisplayName
            ?? chat.title
    }

    func applyRosterDisplayName(_ snapshot: RosterSnapshot) {
        peerRosterName = rosterDisplayName(runtimeSnapshot: snapshot)
        if let peerRosterName {
            peerDisplayName = peerRosterName
        }
    }

    func rosterDisplayName(runtimeSnapshot snapshot: RosterSnapshot?) -> String? {
        snapshot?.items
            .first(where: { $0.jid == chat.peerJID })
            .flatMap { normalizedDisplayName($0.name) }
    }

    func normalizedDisplayName(_ value: String?) -> String? {
        guard let value else { return nil }
        let normalized = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return normalized.isEmpty ? nil : normalized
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
            if synchronizeIfNeeded, snapshot.needsSynchronization, !isOMEMOSynchronizing {
                synchronizeOMEMO()
            }
        } catch {
            updateCanSend()
            setError(error, operation: "omemo.snapshot")
        }
    }

    func updateCanSend() {
        canCall = accountOnline && supportsOMEMO && chat.peerJID != owner && !isBlocked
        canSend = accountOnline
            && supportsOMEMO
            && !isBlocked
            && omemoDialog?.permitsSending == true
    }

    func refreshBlocking(runtime: XMPPRuntime) async {
        guard chat.peerJID != owner else {
            isBlocked = false
            updateCanSend()
            return
        }
        guard let snapshot = try? await runtime.blockingSnapshot(for: owner) else { return }
        isBlocked = snapshot.jids.contains(chat.peerJID.rawValue)
        if isBlocked {
            subtitle = String(localized: "Chat.status.blocked")
        } else if subtitle == String(localized: "Chat.status.blocked") {
            subtitle = String(localized: .chatStatusInactive)
        }
        updateCanSend()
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

    func handle(_ state: MessageChatState) {
        guard !isBlocked else { return }

        switch state {
        case .active:
            subtitle = String(localized: .chatStatusActive)

        case .composing:
            subtitle = String(localized: .chatStatusComposing)

        case .paused, .inactive, .gone:
            subtitle = String(localized: .chatStatusInactive)
        }
    }

    func merge(_ incoming: [MessageSnapshot]) {
        logEncryptionInvariants(in: incoming)
        messages = mergeMessageSnapshots(messages, with: incoming)
        let messageIDs = Set(messages.map(\.localID))
        pendingAttachmentSends.removeAll { messageIDs.contains($0.localID) }
        rebuildItems()
        reconcilePendingReactionRemovals(in: incoming)
        refreshAttachmentStates()
        for message in incoming {
            invalidateReplies(to: message.localID)
        }
        refreshReplyTargets(for: incoming)
    }

    func refreshReplyTargets(for candidates: [MessageSnapshot]) {
        let loadedIDs = Set(messages.map(\.localID))
        let targetIDs = Set(candidates.compactMap { message -> String? in
            guard message.hasReply else { return nil }
            return message.replyLocalID
        })
        guard !targetIDs.isEmpty, let runtime = try? appEnv.xmppRuntime() else { return }

        for targetLocalID in targetIDs {
            guard !loadedIDs.contains(targetLocalID) else { continue }
            guard replyTargetCache[targetLocalID] == nil else { continue }
            guard loadingReplyTargetIDs.insert(targetLocalID).inserted else { continue }

            Task { [weak self] in
                guard let self else { return }
                defer { loadingReplyTargetIDs.remove(targetLocalID) }
                guard
                    let target = try? await runtime.messageDetailSnapshot(
                        targetLocalID,
                        account: owner
                    ),
                    isActive
                else {
                    return
                }
                replyTargetCache[targetLocalID] = target
                invalidateReplies(to: targetLocalID)
            }
        }
    }

    func continuePendingReplyJump() {
        guard let targetLocalID = pendingReplyJumpID else { return }
        if messages.contains(where: { $0.localID == targetLocalID }) {
            nextReplyJumpToken &+= 1
            replyJumpRequest = ChatReplyJumpRequest(
                localID: targetLocalID,
                token: nextReplyJumpToken
            )
            pendingReplyJumpID = nil
            pendingReplyJumpCursor = nil
            return
        }
        guard !isLoadingOlder, !isInitialLoading, !isLatestRefreshLoading, !isArchiveLoading else {
            return
        }
        if let previousCursor = pendingReplyJumpCursor {
            pendingReplyJumpCursor = nil
            guard cursor != previousCursor else {
                pendingReplyJumpID = nil
                return
            }
        }
        guard hasMore else {
            pendingReplyJumpID = nil
            return
        }
        guard let cursor else {
            pendingReplyJumpID = nil
            return
        }
        pendingReplyJumpCursor = cursor
        loadOlder()
    }

    func schedulePendingReplyJumpContinuation() {
        guard pendingReplyJumpID != nil else { return }
        Task { @MainActor [weak self] in
            await Task.yield()
            self?.continuePendingReplyJump()
        }
    }

    func invalidateReplies(to targetLocalID: String) {
        let replyIDs = messages.compactMap { message -> String? in
            message.replyLocalID == targetLocalID ? message.localID : nil
        }
        guard !replyIDs.isEmpty else { return }
        var updatedVersions = messageContentVersions
        for replyLocalID in replyIDs {
            updatedVersions[replyLocalID, default: 0] &+= 1
        }
        messageContentVersions = updatedVersions
    }

    func addAttachments<Item>(
        _ items: [Item],
        using stager: @MainActor (Item) async throws -> MessageAttachmentDraft
    ) async {
        guard canAttach, !items.isEmpty else { return }
        let availableCount = attachmentLimit - pendingAttachments.count
        guard availableCount > 0 else { return }
        if items.count > availableCount {
            reportAttachmentLimitReached()
        }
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

    func handleAttachmentSendEvent(_ event: AttachmentSendEvent) {
        switch event {
        case .changed(let account, let send):
            guard account == owner, send.dialogJID == chat.peerJID else { return }
            guard !messages.contains(where: { $0.localID == send.localID }) else { return }

            if let index = pendingAttachmentSends.firstIndex(where: { $0.localID == send.localID }) {
                pendingAttachmentSends[index] = send
            } else {
                pendingAttachmentSends.append(send)
            }
            rebuildItems()
            appEnv.logChatAttachmentSend(
                owner: owner,
                dialog: chat.peerJID,
                localID: send.localID,
                event: "changed",
                phase: String(describing: send.phase),
                pendingCount: pendingAttachmentSends.count,
                applied: true
            )

        case .removed(let account, let localID):
            guard account == owner else { return }
            let previousCount = pendingAttachmentSends.count
            pendingAttachmentSends.removeAll { $0.localID == localID }
            let applied = pendingAttachmentSends.count != previousCount
            if applied {
                rebuildItems()
            }
            appEnv.logChatAttachmentSend(
                owner: owner,
                dialog: chat.peerJID,
                localID: localID,
                event: "removed",
                phase: "removed",
                pendingCount: pendingAttachmentSends.count,
                applied: applied
            )
        }
    }

    func refreshPendingAttachmentSends() async {
        guard let attachmentService else { return }
        do {
            let restored = try await attachmentService.pendingSends(
                account: owner,
                dialogJID: chat.peerJID
            )
            let messageIDs = Set(messages.map(\.localID))
            let restoredIDs = Set(restored.map(\.localID))
            pendingAttachmentSends.removeAll { send in
                messageIDs.contains(send.localID)
                    || restoredIDs.contains(send.localID)
            }
            pendingAttachmentSends.append(contentsOf: restored.filter { send in
                !messageIDs.contains(send.localID)
            })
            rebuildItems()
        } catch {
            setError(error, operation: "attachment.outbox")
        }
    }

    func rebuildItems() {
        items = ChatScreenLayout.buildItems(messages, pendingSends: pendingAttachmentSends)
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
            invalidateReplies(to: message.localID)
        }
    }

    func removeQueuedAttachments(
        _ queuedAttachments: [(localID: String, attachment: MessageAttachmentDraft)]
    ) {
        let queuedIDs = Set(queuedAttachments.map { $0.attachment.id })
        pendingAttachments.removeAll { queuedIDs.contains($0.id) }
    }

    func scheduleAttachmentSends(
        _ queuedAttachments: [(localID: String, attachment: MessageAttachmentDraft)]
    ) {
        guard !queuedAttachments.isEmpty, let attachmentService else { return }
        let previousTask = attachmentSendTask
        let owner = owner
        let peerJID = chat.peerJID

        attachmentSendTask = Task { @MainActor [weak self] in
            if let previousTask {
                await previousTask.value
            }
            for queued in queuedAttachments {
                do {
                    _ = try await attachmentService.send(
                        body: nil,
                        attachments: [queued.attachment],
                        localID: queued.localID,
                        to: peerJID,
                        account: owner
                    )
                } catch is CancellationError {
                    return
                } catch {
                    self?.setError(error, operation: "attachment.send")
                    continue
                }
            }
        }
    }

    func finishAttachmentStaging(generation: UInt64, error: any Error) {
        guard generation == attachmentStageGeneration else { return }
        isPreparingAttachments = false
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

    // swiftlint:disable:next file_length
}
