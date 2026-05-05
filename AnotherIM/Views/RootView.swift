import SwiftfulRouting
import SwiftUI

struct RootView: View {
    @State private var availability = AccountsState.Availability.fetching
    @State private var call: Call?

    var body: some View {
        Group {
            switch availability {
            case .someEnabled:
                RouterView { _ in
                    MainTabScreen()
                }

            case .allDisabled, .noAccounts:
                RouterView { _ in
                    WelcomeScreen()
                }

            case .fetching:
                StartScreen()
            }
        }
        .if(call.map(shouldShowActiveCallScreen) == true) { view in
            view.overlay {
                if let call {
                    ActiveCallScreen(call: call)
                        .id(call.callId)
                }
            }
        }
        .task {
            await appStore.send(.accounts(.loadFromStorage))
            for await state in await appStore.stateStream() {
                availability = state.accounts.accountsAvailability
                call = state.callState.activeCall
            }
        }
    }
}

private func shouldShowActiveCallScreen(_ call: Call) -> Bool {
    switch call.direction {
    case .outgoing:
        return true

    case .incoming:
        return call.status != .ringing
    }
}
