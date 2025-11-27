import SwiftUI

struct SharedNavBarButton: ToolbarContent {
    let placement: ToolbarItemPlacement
    let image: Image
    let action: () -> Void
    var isEnabled: Bool = true

    init(
        placement: ToolbarItemPlacement,
        image: Image,
        action: @escaping () -> Void,
        isEnabled: Bool = true
    ) {
        self.placement = placement
        self.image = image
        self.action = action
        self.isEnabled = isEnabled
    }

    var body: some ToolbarContent {
        if #available(iOS 26.0, *) {
            ToolbarItem(placement: placement) {
                buttonBody
            }
            .sharedBackgroundVisibility(.hidden)
        } else {
            ToolbarItem(placement: placement) {
                buttonBody
            }
        }
    }

    private var buttonBody: some View {
        Button {
            action()
        } label: {
            image
                .resizable()
                .aspectRatio(contentMode: .fit)
                .foregroundStyle(isEnabled ? Color.Material.Elements.active : .Material.Elements.inactive)
                .font(.head2semibold)
                .frame(width: 20, height: 20)
        }
        .disabled(!isEnabled)
    }
}
