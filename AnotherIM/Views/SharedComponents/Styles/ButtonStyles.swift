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
            .font(.head2semibold)
            .padding(ButtonSizes.padding)
            .frame(maxWidth: .infinity)
            .foregroundStyle(Color.Material.Text.primaryButton)
            .background {
                RoundedRectangle(cornerRadius: ButtonSizes.cornerRadius)
                    .foregroundStyle(isEnabled ? Color.Material.Elements.active : .Material.Shape.separator)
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
            .font(.head2semibold)
            .padding(ButtonSizes.padding)
            .frame(maxWidth: .infinity)
            .foregroundStyle(isEnabled ? Color.Material.Elements.active : .Material.Shape.separator)
            .background {
                RoundedRectangle(cornerRadius: ButtonSizes.cornerRadius)
                    .stroke(isEnabled ? Color.Material.Elements.active : Color.Material.Shape.separator)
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
            .font(.body2semibold)
            .foregroundStyle(Color.Material.Text.main)
            .padding(.vertical, 8)
            .padding(.horizontal, 12)
            .background {
                RoundedRectangle(cornerRadius: UIConstants.defaultCornerRadius)
                    .fill(Color.Material.Background.light)
                    .stroke(Color.Material.Shape.lightBorder, lineWidth: 1)
            }
            .contentShape(Rectangle())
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
