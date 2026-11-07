import SwiftUI

/// A sheet's way out: the system's close button (an xmark) on iOS and macOS
/// 26 and later, `fallback` before.
public struct CloseButton: View {
    let fallback: Text
    let action: () -> Void

    public init(fallback: Text, action: @escaping () -> Void) {
        (self.fallback, self.action) = (fallback, action)
    }

    public var body: some View {
        if #available(iOS 26, macOS 26, *) {
            Button(role: .close, action: action)
        } else {
            Button(action: action) { fallback }
        }
    }
}

/// A toolbar's confirming action: the system's confirm role on 26 and later
/// (prominent glass), the plain title before.
public struct ConfirmButton: View {
    let title: Text
    let action: () -> Void

    public init(_ title: Text, action: @escaping () -> Void) {
        (self.title, self.action) = (title, action)
    }

    public var body: some View {
        if #available(iOS 26, macOS 26, *) {
            Button(role: .confirm, action: action) { title }
        } else {
            Button(action: action) { title }
        }
    }
}

public extension View {
    /// A form's text field with its label beside it on a phone: iOS forms
    /// show only the prompt, which for an example ("wss://") says too little.
    /// The Mac's forms show the field's own label already.
    @ViewBuilder
    func labeled(_ label: Text) -> some View {
        #if os(iOS)
        LabeledContent { self } label: { label }
        #else
        self
        #endif
    }
}
