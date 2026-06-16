import SwiftUI

// MARK: - Item

struct SharedTopBarItem: Identifiable {
    let id = UUID()
    let iconName: String?
    let title: String
    let content: AnyView

    init(
        iconName: String? = nil,
        title: String,
        @ViewBuilder content: () -> some View
    ) {
        self.iconName = iconName
        self.title = title
        self.content = AnyView(content())
    }
}

// MARK: - Top Bar

struct SharedTopBar: View {
    let items: [SharedTopBarItem]
    @Binding var selection: Int

    @Namespace private var underline

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: UIConstants.defaultSpacing) {
                ForEach(items.indices, id: \.self) { index in
                    Button {
                        selection = index
                    } label: {
                        VStack(spacing: 8) {
                            HStack(spacing: UIConstants.defaultSpacing) {
                                if let icon = items[index].iconName {
                                    Image(systemName: icon)
                                }

                                Text(items[index].title)
                            }
                            .foregroundStyle(
                                selection == index ?
                                    Color.Material.Elements.active :
                                    Color.Material.Elements.inactive
                            )
                            .font(.body2semibold)
                            .padding(.horizontal, 8)

                            if selection == index {
                                Rectangle()
                                    .fill(Color.Material.Elements.active)
                                    .frame(height: 2)
                                    .matchedGeometryEffect(id: "underline", in: underline)
                            }
                        }
                        .contentShape(Rectangle())
                        .padding(.horizontal, 8)
                    }
                    .buttonStyle(.plain)
                }
            }
            .frame(height: 30)
            .padding([.top, .horizontal], UIConstants.defaultPadding)
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.9), value: selection)
    }
}

// MARK: - Container

struct SharedTopTabsContainer: View {
    let items: [SharedTopBarItem]
    @State private var selection: Int = 0

    var body: some View {
        VStack(spacing: 0) {
            SharedTopBar(
                items: items,
                selection: $selection
            )

            TabView(selection: $selection) {
                ForEach(items.indices, id: \.self) { index in
                    items[index].content
                        .tag(index)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
        }
    }
}
