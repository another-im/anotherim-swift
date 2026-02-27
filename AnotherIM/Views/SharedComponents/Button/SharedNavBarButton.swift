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
        ToolbarItem(placement: placement) {
            buttonBody
        }
    }

    private var buttonBody: some View {
        Button {
            action()
        } label: {
            image
                .imageScale(.medium)
                .foregroundStyle(isEnabled ? Color.Material.Elements.active : .Material.Elements.inactive)
        }
        .contentShape(Rectangle())
        .disabled(!isEnabled)
    }
}
