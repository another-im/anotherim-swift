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
                .padding(3)
                .background {
                    SharedAquaCapsule()
                }
                .padding(.horizontal, SharedStyle.Padding.default)
                .padding(.bottom, 2)
            }
    }
}

private struct SharedAquaCapsule: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Capsule()
            .fill(baseColor)
            .overlay {
                Capsule()
                    .fill(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(colorScheme == .dark ? 0.18 : 0.72),
                                Color.white.opacity(colorScheme == .dark ? 0.04 : 0.20),
                                Color.black.opacity(colorScheme == .dark ? 0.12 : 0.04)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
            }
            .overlay {
                Capsule()
                    .strokeBorder(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(colorScheme == .dark ? 0.38 : 0.92),
                                Color.white.opacity(0.12),
                                Color.black.opacity(colorScheme == .dark ? 0.32 : 0.12)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 0.75
                    )
            }
            .shadow(color: Color.black.opacity(0.14), radius: 14, x: 0, y: 7)
            .shadow(color: Color.white.opacity(0.16), radius: 1, x: 0, y: -1)
    }

    private var baseColor: Color {
        colorScheme == .dark
            ? Color(red: 0.10, green: 0.11, blue: 0.13).opacity(0.82)
            : Color(red: 0.88, green: 0.94, blue: 0.98).opacity(0.72)
    }
}
