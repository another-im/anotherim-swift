import SwiftUI

/// Block…'s question, one everywhere (anotherim-js views/quiet-actions.ts `confirmBlock`).
struct BlockQuestion: Identifiable {
    enum Kind {
        case contact
        /// a room's private chat: no server refuses it, the app hides them (`PrivateChatBlock`)
        case privateChat
    }

    let kind: Kind
    /// as the question calls them
    let name: String
    let onConfirm: @MainActor () async -> Void

    var id: String { "\(kind) \(name)" }

    var title: String {
        String(localized: "Block.title", defaultValue: "Block \(ReportTarget.shownName(name))?")
    }

    var text: String {
        switch kind {
        case .contact:
            String(localized: "Block.message", defaultValue: "They can't message or call you and are not told. You can unblock them any time.")

        case .privateChat:
            String(localized: "Block.message.privateChat", defaultValue: "Their messages are hidden from you and they are not told. You can unblock them any time.")
        }
    }

    static var action: String { String(localized: "Block.action", defaultValue: "Block…") }
    static var confirm: String { String(localized: "Block.confirm", defaultValue: "Block") }
    static var unblock: String { String(localized: .settingsAccountBlockingUnblock) }
}

private struct BlockQuestionPresenter: ViewModifier {
    @Binding var question: BlockQuestion?

    func body(content: Content) -> some View {
        content.alert(
            question?.title ?? "",
            isPresented: Binding(get: { question != nil }, set: { if !$0 { question = nil } }),
            presenting: question
        ) { asked in
            Button(.globalCancel, role: .cancel) {}
            Button(BlockQuestion.confirm, role: .destructive) {
                Task { await asked.onConfirm() }
            }
        } message: { asked in
            Text(asked.text)
        }
    }
}

extension View {
    /// Block…'s question for this screen: set `question` to ask.
    func blockQuestion(_ question: Binding<BlockQuestion?>) -> some View {
        modifier(BlockQuestionPresenter(question: question))
    }
}
