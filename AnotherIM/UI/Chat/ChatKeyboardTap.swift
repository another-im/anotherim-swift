import SwiftUI

extension View {
    /// a tap on the messages puts the keyboard away and still does what it does there; not on the mac, where it
    /// would only take the keys from the field
    @ViewBuilder
    func tapsKeyboardAway(_ isFocused: Binding<Bool>) -> some View {
        #if targetEnvironment(macCatalyst)
            self
        #else
            gesture(ChatKeyboardTap { isFocused.wrappedValue = false })
        #endif
    }
}

struct ChatKeyboardTap: UIGestureRecognizerRepresentable {
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizer(_: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith _: UIGestureRecognizer) -> Bool {
            true
        }
    }

    let onTap: () -> Void

    func makeCoordinator(converter _: CoordinateSpaceConverter) -> Coordinator {
        Coordinator()
    }

    func makeUIGestureRecognizer(context: Context) -> UITapGestureRecognizer {
        let recognizer = UITapGestureRecognizer()
        recognizer.cancelsTouchesInView = false
        recognizer.delegate = context.coordinator
        return recognizer
    }

    func handleUIGestureRecognizerAction(_ recognizer: UITapGestureRecognizer, context _: Context) {
        if recognizer.state == .ended { onTap() }
    }
}
