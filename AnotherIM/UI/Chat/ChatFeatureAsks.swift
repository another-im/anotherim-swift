import SwiftUI

/// The questions and sheets the chat's later features put over it: taking away a pin for both or for everyone,
/// a message's stored stanza.
struct ChatFeatureAsks: ViewModifier {
    let screen: ChatScreen

    private var viewModel: ChatViewModel { screen.viewModel }

    func body(content: Content) -> some View {
        content
            .alert(
                ChatPinWords.unpinSharedQuestion(forEveryone: viewModel.pins.sharedIsForEveryone),
                isPresented: isPresent(screen.$asksUnpinShared),
                presenting: screen.asksUnpinShared
            ) { message in
                Button(String(localized: .globalCancel), role: .cancel) {}
                Button(String(localized: "ChatsList.actions.unpin", defaultValue: "Unpin"), role: .destructive) {
                    viewModel.pins.unpinShared(message)
                }
            }
            .sheet(item: screen.$xmlMessage) { message in
                ChatXMLSheet(load: { try await viewModel.rawXML(of: message) })
                    .presentationDetents([.medium, .large])
                    .presentationDragIndicator(.visible)
            }
    }

    private func isPresent<T>(_ value: Binding<T?>) -> Binding<Bool> {
        Binding(get: { value.wrappedValue != nil }, set: { if !$0 { value.wrappedValue = nil } })
    }
}
