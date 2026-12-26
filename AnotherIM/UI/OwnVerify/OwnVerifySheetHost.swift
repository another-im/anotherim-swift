import SwiftUI

/// Shows the comparison running with another device of the account, one at a time: over the tabs, after a
/// certificate's and a key's question. Closed by its own button only.
struct OwnVerifySheetHost: ViewModifier {
    @EnvironmentObject private var env: AppEnvironment
    @ObservedObject var verify: OwnVerify
    let isActive: Bool

    func body(content: Content) -> some View {
        content.sharedSheet(item: Binding(get: { isActive ? verify.shown : nil }, set: { _ in })) { shown in
            VerifySheet(subject: .ownDevice(verify, opened: shown))
                .environmentObject(env)
        }
    }
}
