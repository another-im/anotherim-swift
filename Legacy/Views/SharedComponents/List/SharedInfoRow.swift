import SwiftUI

struct SharedInfoRow<TopItem: View, TrailingItem: View>: View {
    let title: String
    let topItem: TopItem
    let value: AttributedString
    let trailingItem: TrailingItem
    var action: (() -> Void)?

    init(
        title: String,
        @ViewBuilder topItem: () -> TopItem,
        value: AttributedString,
        @ViewBuilder trailingItem: () -> TrailingItem,
        action: (() -> Void)? = nil
    ) {
        self.title = title
        self.topItem = topItem()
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
                    HStack(spacing: UIConstants.defaultSpacing) {
                        Text(title)
                            .font(.body4)

                        Spacer()

                        topItem
                    }

                    Text(value)
                        .font(.body2)
                }
                .foregroundStyle(Color.Material.Text.main)
                .multilineTextAlignment(.leading)

                trailingItem
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - System Icon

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

// MARK: - Initializators

extension SharedInfoRow where TopItem == EmptyView, TrailingItem == EmptyView {
    init(
        title: String,
        value: AttributedString,
        action: (() -> Void)? = nil
    ) {
        self.init(
            title: title,
            topItem: { EmptyView() },
            value: value,
            trailingItem: { EmptyView() },
            action: action
        )
    }
}

extension SharedInfoRow where TopItem == EmptyView {
    init(
        title: String,
        value: AttributedString,
        @ViewBuilder trailingItem: () -> TrailingItem,
        action: (() -> Void)? = nil
    ) {
        self.init(
            title: title,
            topItem: { EmptyView() },
            value: value,
            trailingItem: trailingItem,
            action: action
        )
    }
}

extension SharedInfoRow where TopItem == SharedInfoItemSystemIcon, TrailingItem == EmptyView {
    init(
        title: String,
        titleIconName: String? = nil,
        value: AttributedString,
        action: (() -> Void)? = nil
    ) {
        self.init(
            title: title,
            topItem: { SharedInfoItemSystemIcon(iconName: titleIconName) },
            value: value,
            trailingItem: { EmptyView() },
            action: action
        )
    }
}

extension SharedInfoRow where TopItem == EmptyView, TrailingItem == SharedInfoItemSystemIcon {
    init(
        title: String,
        value: AttributedString,
        trailingIconName: String? = nil,
        action: (() -> Void)? = nil
    ) {
        self.init(
            title: title,
            topItem: { EmptyView() },
            value: value,
            trailingItem: { SharedInfoItemSystemIcon(iconName: trailingIconName) },
            action: action
        )
    }
}
