import SwiftUI

struct SharedIconCircleButton: View {
    let icon: Image
    let iconColor: Color
    let backgroundColor: Color
    let action: () -> Void
    var isEnabled: Bool = true

    init(
        icon: Image,
        iconColor: Color,
        backgroundColor: Color,
        action: @escaping () -> Void,
        isEnabled: Bool = true
    ) {
        self.icon = icon
        self.iconColor = iconColor
        self.backgroundColor = backgroundColor
        self.action = action
        self.isEnabled = isEnabled
    }

    var body: some View {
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
    }
}
