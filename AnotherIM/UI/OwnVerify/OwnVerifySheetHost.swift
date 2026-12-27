import SwiftUI

/// Shows the comparison running with another device of the account, one at a time: over the tabs, after a
/// certificate's and a key's question. Closed by its own button only.
struct OwnVerifySheetHost: ViewModifier {
    @EnvironmentObject private var env: AppEnvironment
    @ObservedObject var verify: OwnVerify
    let isActive: Bool
    var onDismiss: (() -> Void)?
    @State private var draft = VerifyOwnDraft()

    func body(content: Content) -> some View {
        content.sharedSheet(item: Binding(get: { isActive ? verify.shown : nil }, set: { _ in }), onDismiss: onDismiss) { shown in
            VerifySheet(subject: .ownDevice(verify, opened: shown, draft: draft))
                .environmentObject(env)
        }
        // not as it closes: the sheet is still seen going
        .onChange(of: verify.shown?.session.sid) { _, sid in
            if sid != nil { draft = VerifyOwnDraft() }
        }
    }
}
