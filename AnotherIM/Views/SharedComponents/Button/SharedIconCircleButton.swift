import SwiftUI

struct SharedIconCircleButton: View {
    let icon: Image
    let iconColor: Color
    let backgroundColor: Color
    let title: String
    @Binding var isEnabled: Bool
    let action: () -> Void

    init(
        icon: Image,
        iconColor: Color,
        backgroundColor: Color,
        title: String = "",
        isEnabled: Binding<Bool> = .constant(true),
        action: @escaping () -> Void
    ) {
        self.icon = icon
        self.iconColor = iconColor
        self.backgroundColor = backgroundColor
        self.title = title
        self._isEnabled = isEnabled
        self.action = action
    }

    var body: some View {
        VStack(spacing: UIConstants.mediumSpacing) {
            Button {
                action()
            } label: {
                icon
                    .resizable()
                    .scaledToFit()
                    .foregroundStyle(iconColor)
                    .frame(width: 32, height: 32)
                    .padding(UIConstants.defaultPadding)
                    .background {
                        Circle()
                            .fill(backgroundColor)
                    }
            }
            .disabled(!isEnabled)
            .buttonStyle(PressableButtonStyle())

            if !title.isEmpty {
                Text(title)
                    .font(.body4)
                    .foregroundStyle(Color.Material.Elements.active)
            }
        }
        .frame(maxWidth: .infinity)
    }
}
