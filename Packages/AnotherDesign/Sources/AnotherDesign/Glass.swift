import SwiftUI

public extension View {
    /// Liquid Glass on iOS/macOS 26 and later, a material before. Glass is
    /// for what floats over the content (bars, buttons, the composer), not
    /// for the content itself. `interactive`: a button's glass, which reacts
    /// to the touch.
    @ViewBuilder
    func anotherGlass(in shape: some Shape = .capsule, interactive: Bool = false) -> some View {
        if #available(iOS 26, macOS 26, *) {
            glassEffect(interactive ? .regular.interactive() : .regular, in: shape)
        } else {
            background(.regularMaterial, in: shape)
        }
    }
}

/// Glass shapes that sit side by side (a row of call buttons, the composer
/// and what pops up over it): on 26 and later they are drawn together and
/// blend when closer than `spacing`; before, the content as it is.
public struct AnotherGlassGroup<Content: View>: View {
    let spacing: CGFloat?
    let content: Content

    public init(spacing: CGFloat? = nil, @ViewBuilder content: () -> Content) {
        self.spacing = spacing
        self.content = content()
    }

    public var body: some View {
        if #available(iOS 26, macOS 26, *) {
            GlassEffectContainer(spacing: spacing) { content }
        } else {
            content
        }
    }
}

public extension View {
    /// The prominent button in the app's accent with its label in `onAccent`:
    /// the system's white label is unreadable on the dark theme's pale accent.
    func prominentButton() -> some View {
        buttonStyle(.borderedProminent).foregroundStyle(.onAccent)
    }
}
