import SwiftfulRouting
import SwiftUI

struct RootView: View {
    @State private var availability = AccountsState.Availability.fetching

    @State private var isCalling = false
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
        .if(isCalling) { view in
            view.overlay {
                // its safe here, because "isCalling" means call exists
                // swiftlint:disable:next force_unwrapping
                ActiveCallScreen(call: call!)
            }
        }
        .task {
            await appStore.send(.accounts(.loadFromStorage))
            for await state in await appStore.stateStream() {
                availability = state.accounts.accountsAvailability
                call = state.callState.activeCall
                isCalling = state.callState.activeCall?.status.rawValue ?? 0 >= 1
            }
        }
    }
}
