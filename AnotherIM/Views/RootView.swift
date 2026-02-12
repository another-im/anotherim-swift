import SwiftfulRouting
import SwiftUI

struct RootView: View {
    @State private var availability = AccountsState.Availability.fetching
    @State private var isCalling = false

    // @StateObject var videoBridge = CallVideoBridge()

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
                ActiveCallScreen()
            }
        }
        // .task {
        //     let handle = videoBridge.makeHandle()
        //     await appStore.send(.call(.registerVideoHandle(handle)))
        //
        //     await appStore.send(.accounts(.loadFromStorage))
        //     for await state in await appStore.stateStream() {
        //         availability = state.accounts.accountsAvailability
        //         isCalling = state.call.activeCall != nil
        //     }
        // }
        // .environmentObject(videoBridge)
    }
}
