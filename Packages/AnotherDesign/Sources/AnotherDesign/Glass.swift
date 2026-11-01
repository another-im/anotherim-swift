import SwiftUI

public extension View {
    /// Liquid Glass on iOS/macOS 26 and later, a material before.
    @ViewBuilder
    func anotherGlass(in shape: some Shape = .capsule) -> some View {
        if #available(iOS 26, macOS 26, *) {
            glassEffect(.regular, in: shape)
        } else {
            background(.regularMaterial, in: shape)
        }
    }
}
