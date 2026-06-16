import another_tca_swift
import another_xmpp_swift
import Foundation

enum AttachmentError: Equatable, LocalizedError {
    case fileTooLarge
    case forbidden
    case uploadFailed
    case unableToWriteOnDisk
}

enum AttachmentReducer {
    static func reduce(state: AppState, action: AppAction) -> AppState {
        var newState = state

        switch action {
//        case .conversation(.attachmentFailed(let dialogId, let error)):
//            guard newState.conversation.current?.id == dialogId else {
//                break
//            }
//
//            newState.conversation.attachmentError = error
//
//        case .conversation(.clearAttachmentError):
//            newState.conversation.attachmentError = nil
//
//        case .clients(.clientEventReceived(_, event: .disco(.serverInfoUpdated(let info)))):
//            newState.login.maxAttachmentSizeBytes = info.maxUploadFileSize

        default:
            break
        }

        return newState
    }

    static func middleware(state: AppState, action: AppAction, env: AppEnvironment) async -> AsyncStream<AppAction> {
        switch action {
//        case .conversation(.sendAttachment(let fileContainerWrapper)):
//            guard
//                let conversation = state.conversation.current,
//                let bareJid = state.accounts.list.first?.bareJidStr
//            else {
//                return .none
//            }
//
//            return .just(
//                .clients(.clientSend(
//                    bareJid: bareJid,
//                    action: .messages(.sendAttachment(dialogId: conversation.id, attachment: fileContainerWrapper.container, keys: fileContainerWrapper.keys))
//                ))
//            )
//
//        case .clients(.clientEventReceived(_, let event)):
//            switch event {
//            case .attachments(.downloaded(let dialogId, let messageId, let fileContainer, let encryptionKeys)):
//                do {
//                    guard
//                        let currentUserJid = state.accounts.list.first?.bareJidStr,
//                        let fileManager = await env.fileManager
//                    else {
//                        return .none
//                    }
//
//                    var newFileContainer = fileContainer
//                    var keys: FileContainer.Keys?
//                    switch newFileContainer.filetype {
//                    case "jpeg", "jpg":
//                        if let encryptionKeys, newFileContainer.isEncrypted {
//                            try newFileContainer.decrypt(with: encryptionKeys)
//                            let thumbnailData = try await env.thumbnailGenerator.generateImageThumbnail(from: newFileContainer.file)
//                            newFileContainer = FileContainer(file: newFileContainer.file, thumbnail: thumbnailData, filetype: newFileContainer.filetype)
//                            keys = encryptionKeys
//                            try newFileContainer.encrypt(with: encryptionKeys)
//                        } else {
//                            if isChatSecure(conversationId: dialogId) {
//                                let thumbnailData = try await env.thumbnailGenerator.generateImageThumbnail(from: newFileContainer.file)
//                                newFileContainer = FileContainer(file: newFileContainer.file, thumbnail: thumbnailData, filetype: newFileContainer.filetype)
//                                let newKeys = try FileContainer.generateKeys()
//                                try newFileContainer.encrypt(with: newKeys)
//                                keys = newKeys
//                            } else {
//                                let thumbnailData = try await env.thumbnailGenerator.generateImageThumbnail(from: newFileContainer.file)
//                                newFileContainer = FileContainer(file: newFileContainer.file, thumbnail: thumbnailData, filetype: newFileContainer.filetype)
//                            }
//                        }
//
//                    case "mov", "mp4":
//                        if let encryptionKeys, newFileContainer.isEncrypted {
//                            try newFileContainer.decrypt(with: encryptionKeys)
//                            let thumbnailData = try await env.thumbnailGenerator.generateVideoThumbnail(from: newFileContainer.file)
//                            newFileContainer = FileContainer(file: newFileContainer.file, thumbnail: thumbnailData, filetype: newFileContainer.filetype)
//                            keys = encryptionKeys
//                            try newFileContainer.encrypt(with: encryptionKeys)
//                        } else {
//                            if isChatSecure(conversationId: dialogId) {
//                                let thumbnailData = try await env.thumbnailGenerator.generateVideoThumbnail(from: newFileContainer.file)
//                                newFileContainer = FileContainer(file: newFileContainer.file, thumbnail: thumbnailData, filetype: newFileContainer.filetype)
//                                let newKeys = try FileContainer.generateKeys()
//                                try newFileContainer.encrypt(with: newKeys)
//                                keys = newKeys
//                            } else {
//                                let thumbnailData = try await env.thumbnailGenerator.generateVideoThumbnail(from: newFileContainer.file)
//                                newFileContainer = FileContainer(file: newFileContainer.file, thumbnail: thumbnailData, filetype: newFileContainer.filetype)
//                            }
//                        }
//
//                    default:
//                        return .none
//                    }
//
//                    let userDirectory = try await fileManager.directoryForUser(withJid: currentUserJid)
//                    let filename = fileContainer.uuid
//                    let url = userDirectory.appendingPathComponent(filename)
//                    guard let data = newFileContainer.toData() else { throw AttachmentError.unableToWriteOnDisk }
//                    try data.write(to: url)
//
//                    let wrapper = FileContainerWrapper(container: newFileContainer, keys: keys)
//
//                    return .just(.conversation(.attachmentDownloaded(dialogId: dialogId, messageId: messageId, wrapper: wrapper)))
//                } catch {
//                    return .just(.conversation(.attachmentFailed(dialogId: dialogId, error: .unableToWriteOnDisk)))
//                }
//
//            case .attachments(.error(let dialogId, let error)):
//                switch error {
//                case .fileTooLarge:
//                    return .just(.conversation(.attachmentFailed(dialogId: dialogId, error: .fileTooLarge)))
//
//                case .forbidden:
//                    return .just(.conversation(.attachmentFailed(dialogId: dialogId, error: .forbidden)))
//
//                case .uploadFailed, .wrongRequest, .noSupport, .downloadFailed:
//                    return .just(.conversation(.attachmentFailed(dialogId: dialogId, error: .uploadFailed)))
//
//                @unknown default:
//                    return .just(.conversation(.attachmentFailed(dialogId: dialogId, error: .uploadFailed)))
//                }
//
//            default:
//                return .none
//            }

        default:
            return .none
        }
    }

    private static func isChatSecure(conversationId: String) -> Bool {
        let globalEncryptionOn = UserData.General.Security.encryptionEnabled

        // If global encryption is enabled, the chat is treated as secure.
        if globalEncryptionOn {
            return true
        }

        // If the chat is explicitly listed as unsecured, it is not secure.
        if let unsecuredChats = UserData.Chats.List.unsecuredChats[conversationId] {
            return !unsecuredChats.contains(conversationId)
        }

        // No explicit override for this chat.
        return false
    }
}
