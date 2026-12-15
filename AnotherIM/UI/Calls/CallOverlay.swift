import SwiftUI
import UIKit

/// The one-to-one call's screen over the app.
struct CallOverlay: View {
    @ObservedObject var calls: CallsModel

    var body: some View {
        if let call = calls.activeCall, call.direction == .outgoing || !call.isIncomingRinging || call.isKnownToCallKit {
            CallScreen(calls: calls, call: call)
                .id(call.id)
                .onAppear {
                    UIApplication.shared.sendAction(
                        #selector(UIResponder.resignFirstResponder),
                        to: nil,
                        from: nil,
                        for: nil
                    )
                }
                .transition(.opacity)
                .zIndex(1000)
        }
    }
}
