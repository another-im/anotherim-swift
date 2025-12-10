import SwiftUI

struct SharedInfoRow<TrailingItem: View>: View {
    let title: String
    let value: String
    let trailingItem: TrailingItem
    var action: (() -> Void)?

    init(
        title: String,
        value: String,
        @ViewBuilder trailingItem: () -> TrailingItem,
        action: (() -> Void)? = nil
    ) {
        self.title = title
        self.value = value
        self.trailingItem = trailingItem()
        self.action = action
    }

    var body: some View {
        Button {
            action?()
        } label: {
            HStack(spacing: UIConstants.defaultSpacing) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(title)
                        .font(.body4)

                    Text(value)
                        .font(.body2)
                }
                .foregroundStyle(Color.Material.Text.main)
                .multilineTextAlignment(.leading)

                Spacer()

                trailingItem
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct SharedInfoItemSystemIcon: View {
    let iconName: String?

    var body: some View {
        if let iconName {
            Image(systemName: iconName)
                .font(.head2semibold)
                .foregroundStyle(Color.Material.Elements.active)
                .symbolRenderingMode(.hierarchical)
                .frame(width: 24, height: 24, alignment: .center)
        } else {
            EmptyView()
        }
    }
}

extension SharedInfoRow where TrailingItem == SharedInfoItemSystemIcon {
    init(
        title: String,
        value: String,
        iconName: String? = nil,
        action: (() -> Void)? = nil
    ) {
        self.init(
            title: title,
            value: value,
            trailingItem: { SharedInfoItemSystemIcon(iconName: iconName) },
            action: action
        )
    }
}
