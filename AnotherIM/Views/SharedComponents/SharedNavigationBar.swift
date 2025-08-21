import SwiftUI

struct SharedNavBarButton: View {
    let image: Image?
    let action: () -> Void
    var isEnabled: Bool = true

    init(
        image: Image,
        action: @escaping () -> Void,
        isEnabled: Bool = true
    ) {
        self.image = image
        self.action = action
        self.isEnabled = isEnabled
    }

    var body: some View {
        Button {
            action()
        } label: {
            image
                .foregroundStyle(isEnabled ? Color.Material.Elements.active : .Material.Elements.inactive)
                .font(.head2semibold)
                .frame(height: 44)
                .tappablePadding(.symmetric(12)) {
                    action()
                }
        }
        .disabled(!isEnabled)
    }
}

struct SharedNavBarText: View {
    let text: String
    let action: (() -> Void)?

    init(
        text: String,
        action: (() -> Void)? = nil
    ) {
        self.text = text
        self.action = action
    }

    var body: some View {
        Text(text)
            .font(.head2semibold)
            .foregroundStyle(Color.Material.Text.main)
            .tappablePadding(.init(top: 8, leading: 24, bottom: 8, trailing: 24)) {
                action?()
            }
    }
}

struct SharedNavigationBar: View {
    var leftButton: SharedNavBarButton?
    var centerText: SharedNavBarText?
    var rightButton: SharedNavBarButton?

    var body: some View {
        ZStack {
            Color.Material.Background.dark
                .ignoresSafeArea()

            HStack(alignment: .center) {
                VStack {
                    if let leftButton {
                        leftButton
                    }
                }
                .frame(minWidth: 40)
                
                Spacer()

                VStack {
                    if let rightButton {
                        rightButton
                    }
                }
                .frame(minWidth: 40)
            }

            if centerText != nil {
                centerText
            }
        }
        .frame(height: 44)
    }
}
