import another_tca_swift
import another_xmpp_swift
import Foundation
import UIKit
import UserNotifications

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

        case .push(.authorizationResult(let granted)):
            newState.pushState.notificationAuthorizationGranted = granted
            newState.pushState.lastAuthorizationError = nil

        case .push(.authorizationFailed(let reason)):
            newState.pushState.lastAuthorizationError = reason

        case .push(.registerForRemoteNotifications):
            newState.pushState.remoteNotificationsRegistrationRequested = true

        default:
            break
        }
        return newState
    }

    static func middleware(state: AppState, action: AppAction, env _: AppEnvironment) async -> AsyncStream<AppAction> {
        switch action {
        case .push(.bootstrap):
            var actions: [AppAction] = []
            if let tokenHex = UserData.Push.regularApnsTokenHex {
                actions.append(.push(.apnsTokenReceived(tokenHex)))
            }
            actions.append(.push(.requestAuthorization))
            return .seq(actions)

        case .push(.requestAuthorization):
            do {
                let granted = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
                return .seq([
                    .push(.authorizationResult(granted: granted)),
                    .push(.registerForRemoteNotifications)
                ])
            } catch {
                return .seq([
                    .push(.authorizationFailed(error.localizedDescription)),
                    .push(.registerForRemoteNotifications)
                ])
            }

        case .push(.registerForRemoteNotifications):
            await MainActor.run {
                UIApplication.shared.registerForRemoteNotifications()
            }

            return .none

        case .push(.apnsTokenReceived(let tokenHex)):
            UserData.Push.regularApnsTokenHex = tokenHex
            return .just(.push(.syncRegistrations))

        case .push(.syncRegistrations):
            return syncRegistrations(state: state)

        case .push(.remoteNotificationReceived):
            return .just(.accounts(.reconnectAll))

        case .push(.notificationTapped):
            return .just(.accounts(.reconnectAll))

        case .accounts(.loadedFromStorage):
            return .just(.push(.syncRegistrations))

        case .clients(.clientAttached):
            return .just(.push(.syncRegistrations))

        case .accounts(.reconnectAll):
            return .just(.push(.syncRegistrations))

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

    private static func syncRegistrations(state: AppState) -> AsyncStream<AppAction> {
        guard let tokenHex = state.pushState.regularApnsTokenHex, !tokenHex.isEmpty else {
            return .none
        }

        let activeAccounts = state.accounts.list.filter(\.isActive)
        guard !activeAccounts.isEmpty else {
            return .none
        }

        let config = PushConfigFactory.current

        let registration = PushRegistration(
            serviceJid: config.serviceJid,
            node: tokenHex,
            publishOptions: PushPublishOptions(fields: [
                .init(
                    name: "pushModule",
                    values: [config.pushModule]
                )
            ]),
            kind: .regular
        )

        let actions: [AppAction] = activeAccounts.map { account in
            .clients(.clientSend(
                bareJid: account.bareJidStr,
                action: .push(.sync([registration]))
            ))
        }

        return .seq(actions)
    }
}

private extension String {
    var pushNodePreview: String {
        guard count > 8 else { return self }
        return "\(prefix(4))...\(suffix(4))"
    }
}
