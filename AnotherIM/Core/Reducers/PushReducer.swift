import another_tca_swift
import another_xmpp_swift
import Foundation

enum PushReducer {
    static func reduce(state: AppState, action: AppAction) -> AppState {
        var newState = state
        switch action {
        case .push(.apnsTokenReceived(let tokenHex)):
            newState.pushState.regularApnsTokenHex = tokenHex
            newState.pushState.lastRegistrationError = nil

        case .push(.apnsRegistrationFailed(let reason)):
            newState.pushState.lastRegistrationError = reason

        case .clients(.clientEventReceived(let bareJid, .push(let event))):
            reduceClientPushEvent(state: &newState, bareJid: bareJid, event: event)

        default:
            break
        }
        return newState
    }

    static func middleware(state _: AppState, action: AppAction, env _: AppEnvironment) async -> AsyncStream<AppAction> {
        switch action {
        case .push(.bootstrap):
            if let tokenHex = UserData.Push.regularApnsTokenHex {
                return .just(.push(.apnsTokenReceived(tokenHex)))
            }
            return .none

        case .push(.apnsTokenReceived(let tokenHex)):
            UserData.Push.regularApnsTokenHex = tokenHex
            return .just(.push(.syncRegistrations))

        case .push(.syncRegistrations):
            return .none

        case .push(.remoteNotificationReceived):
            return .just(.accounts(.reconnectAll))

        case .push(.notificationTapped):
            return .just(.accounts(.reconnectAll))

        default:
            return .none
        }
    }

    private static func reduceClientPushEvent(state: inout AppState, bareJid: String, event: ClientEvent.Push) {
        switch event {
        case .supportUpdated(let isSupported):
            state.pushState.registrationStatusByAccount[bareJid] = .supportUpdated(isSupported)

        case .enabled(let registration):
            state.pushState.registrationStatusByAccount[bareJid] = .enabled(
                serviceJid: registration.serviceJid,
                nodePreview: registration.node.pushNodePreview
            )

        case .disabled(let serviceJid, let node):
            state.pushState.registrationStatusByAccount[bareJid] = .disabled(
                serviceJid: serviceJid,
                nodePreview: node.pushNodePreview
            )

        case .error(let error):
            state.pushState.registrationStatusByAccount[bareJid] = .failed(
                operation: "\(error.operation)",
                serviceJid: error.registration.serviceJid,
                nodePreview: error.registration.node.pushNodePreview,
                reason: error.stanzaError
            )
        }
    }
}

private extension String {
    var pushNodePreview: String {
        guard count > 8 else { return self }
        return "\(prefix(4))...\(suffix(4))"
    }
}
