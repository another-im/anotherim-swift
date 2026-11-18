import SwiftUI

private enum ButtonSizes {
    static let padding = 16.0
    static let cornerRadius = 12.0
    static let scaleEffect: CGFloat = 0.9
    static let opacity: Double = 0.6
}

struct PrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration
            .label
            .font(SharedStyle.Fonts.button)
            .padding(ButtonSizes.padding)
            .frame(maxWidth: .infinity)
            .foregroundStyle(SharedStyle.Colors.Text.primaryButton)
            .background {
                RoundedRectangle(cornerRadius: ButtonSizes.cornerRadius)
                    .foregroundStyle(isEnabled ? SharedStyle.Colors.Elements.activeFill : SharedStyle.Colors.Shape.separator)
            }
            .contentShape(Rectangle())
            .scaleEffect(configuration.isPressed ? ButtonSizes.scaleEffect : 1.0)
            .opacity(configuration.isPressed ? ButtonSizes.opacity : 1.0)
            .animation(.easeInOut(duration: 0.1), value: configuration.isPressed)
    }
}

struct SecondaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration
            .label
            .font(SharedStyle.Fonts.button)
            .padding(ButtonSizes.padding)
            .frame(maxWidth: .infinity)
            .foregroundStyle(isEnabled ? SharedStyle.Colors.Elements.active : SharedStyle.Colors.Shape.separator)
            .background {
                RoundedRectangle(cornerRadius: ButtonSizes.cornerRadius)
                    .stroke(isEnabled ? SharedStyle.Colors.Elements.active : SharedStyle.Colors.Shape.separator)
            }
            .contentShape(Rectangle())
            .scaleEffect(configuration.isPressed ? ButtonSizes.scaleEffect : 1.0)
            .opacity(configuration.isPressed ? ButtonSizes.opacity : 1.0)
            .animation(.easeInOut(duration: 0.1), value: configuration.isPressed)
    }
}

struct MicroButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration
            .label
            .font(SharedStyle.Fonts.callout.weight(.semibold))
            .foregroundStyle(SharedStyle.Colors.Text.main)
            .padding(.vertical, SharedStyle.Space.x8)
            .padding(.horizontal, SharedStyle.Space.x12)
            .background {
                Capsule()
                    .fill(SharedStyle.Colors.Background.light)
                    .stroke(SharedStyle.Colors.Shape.lightBorder, lineWidth: 1)
            }
            .contentShape(Capsule())
            .scaleEffect(configuration.isPressed ? ButtonSizes.scaleEffect : 1.0)
            .opacity(configuration.isPressed ? ButtonSizes.opacity : 1.0)
            .animation(.easeInOut(duration: 0.1), value: configuration.isPressed)
    }
}

struct PressableButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration
            .label
            .contentShape(Rectangle())
            .scaleEffect(configuration.isPressed ? ButtonSizes.scaleEffect : 1.0)
            .opacity(configuration.isPressed || !isEnabled ? ButtonSizes.opacity : 1.0)
            .animation(.easeInOut(duration: 0.1), value: configuration.isPressed)
    }
}
