import SwiftUI

struct UnionTabView<Tab: Hashable, Content: View, TabItemContent: View>: View {
    @Binding var selection: Tab
    let tabs: [Tab]
    private let content: Content
    private let tabItemView: (Tab) -> TabItemContent

    init(
        selection: Binding<Tab>,
        tabs: [Tab],
        @ViewBuilder content: () -> Content,
        @ViewBuilder item: @escaping (Tab) -> TabItemContent
    ) {
        _selection = selection
        self.tabs = tabs
        self.content = content()
        tabItemView = item
    }

    var body: some View {
        content
            .safeAreaInset(edge: .bottom, spacing: 0) {
                HStack(spacing: 0) {
                    ForEach(tabs, id: \.self) { tab in
                        tabItemView(tab)
                            .padding(.vertical, 4)
                            .frame(minWidth: 80)
                            .frame(height: 58)
                    }
                }
                .background(Color.Material.Background.dark)
                .clipShape(Capsule())
                .padding(2)
                .padding(.horizontal, UIConstants.Padding.default)
            }
    }
}
