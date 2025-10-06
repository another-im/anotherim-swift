import another_tca_swift
import Foundation

enum AttachmentError: Equatable, Sendable, LocalizedError {
    case fileTooLarge
    case forbidden
    case unableToWriteOnDisk
}

enum AttachmentReducer: Sendable {
    static func reduce(state: AppState, action: AppAction) -> AppState {
        var newState = state
        
        switch action {
        case .conversation(.attachmentFailed(let dialogId, let error)):
            guard newState.conversation.current?.id == dialogId else {
                break
            }
            
            newState.conversation.attachmentError = error
            
        default:
            break
        }
        
        return newState
    }
    
    static func middleware(state: AppState, action: AppAction, env: AppEnvironment) async -> AsyncStream<AppAction> {
        switch action {
        case .conversation(.sendAttachment(let fileContainerWrapper)):
            // swiftlint:disable indentation_width
            guard let conversation = state.conversation.current,
                  let bareJid = state.accounts.list.first?.bareJidStr else {
                return .none
            }
            
            return .just(.clients(.clientSend(
                bareJid: bareJid,
                action: .messages(.sendAttachment(dialogId: conversation.id, attachment: fileContainerWrapper.container, keys: fileContainerWrapper.keys))))
            )
            // swiftlint:enable indentation_width
            
        case .clients(.clientEventReceived(_, let event)):
            switch event {
            case .attachments(.downloaded(let dialogId, let messageId, let fileContainer, let encryptionKeys)):
                do {
                    // swiftlint:disable indentation_width
                    guard let currentUserJid = state.accounts.list.first?.bareJidStr,
                          let fileManager = await env.fileManager else {
                        return  .none
                    }
                    // swiftlint:enable indentation_width
                    
                    let userDirectory = try await fileManager.directoryForUser(withJid: currentUserJid)
                    let filename = fileContainer.uuid
                    let url = userDirectory.appendingPathComponent(filename)
                    
                    try fileContainer.file.write(to: url)
                    let wrapper = FileContainerWrapper(container: fileContainer, keys: encryptionKeys)
                    
                    return .just(.conversation(.attachmentDownloaded(dialogId: dialogId, messageId: messageId, wrapper: wrapper)))
                } catch {
                    return .just(.conversation(.attachmentFailed(dialogId: dialogId, error: .unableToWriteOnDisk)))
                }
                
            case .attachments(.error(let dialogId, let error)):
                switch error {
                case .fileTooLarge:
                    // TODO: add compress, show error if file too big after compressing
                    return .none
                    
                case .forbidden:
                    return .just(.conversation(.attachmentFailed(dialogId: dialogId, error: .forbidden)))
                    
                default:
                    return .none
                }
                
            default:
                return .none
            }
            
        default:
            return .none
        }
    }
}
