import SwiftfulRouting
import SwiftUI

struct RootView: View {
    @State private var availability = AccountsState.Availability.fetching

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
        // .if(true) { view in
        //     view.overlay {
        //         Text("CALL ME")
        //     }
        // }
        .task {
            await appStore.send(.accounts(.loadFromStorage))
            for await state in await appStore.stateStream() {
                availability = state.accounts.accountsAvailability
            }
        }
    }
}
