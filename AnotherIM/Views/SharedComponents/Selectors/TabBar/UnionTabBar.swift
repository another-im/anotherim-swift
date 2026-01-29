import SwiftUI

struct UnionTabView<Tab: Hashable, Content: View, TabItemContent: View>: View {
    @Binding var selection: Tab
    let tabs: [Tab]
    let content: Content
    let tabItemView: (Tab) -> TabItemContent

    init(
        selection: Binding<Tab>,
        tabs: [Tab],
        @ViewBuilder content: () -> Content,
        @ViewBuilder item: @escaping (Tab) -> TabItemContent
    ) {
        self._selection = selection
        self.tabs = tabs
        self.content = content()
        self.tabItemView = item
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            content

            Group {
                if #available(iOS 26, *) {
                    glassTabBar
                } else {
                    legacyTabBar
                }
            }
            .padding(.horizontal, UIConstants.defaultPadding)
        }
    }

    private var selectedIndex: Int {
        tabs.firstIndex(of: selection) ?? 0
    }

    @available(iOS 26, *)
    private var glassTabBar: some View {
        HStack(spacing: 0) {
            ForEach(tabs, id: \.self) { tab in
                tabItemView(tab)
                    .padding(.vertical, 4)
                    .frame(minWidth: 80)
                    .frame(height: 58)
            }
        }
        .clipShape(Capsule())
        .allowsHitTesting(false)
        .background {
            GeometryReader { geometry in
                InteractiveSegmentedControl(
                    size: geometry.size,
                    selectedIndex: Binding(
                        get: { selectedIndex },
                        set: { newIndex in
                            if newIndex < tabs.count {
                                selection = tabs[newIndex]
                            }
                        }
                    ),
                    itemCount: tabs.count
                )
            }
        }
        .padding(2)
        .glassEffect(.regular.interactive(), in: .capsule)
    }

    private var legacyTabBar: some View {
        HStack(spacing: 0) {
            ForEach(tabs, id: \.self) { tab in
                tabItemView(tab)
                    .padding(.vertical, 4)
                    .frame(minWidth: 80)
                    .frame(height: 58)
            }
        }
        .allowsHitTesting(false)
        .background {
            GeometryReader { geometry in
                InteractiveSegmentedControl(
                    size: geometry.size,
                    selectedIndex: Binding(
                        get: { selectedIndex },
                        set: { newIndex in
                            if newIndex < tabs.count {
                                selection = tabs[newIndex]
                            }
                        }
                    ),
                    itemCount: tabs.count
                )
            }
        }
        .clipShape(Capsule())
        .padding(2)
    }
}

@MainActor
struct InteractiveSegmentedControl: UIViewRepresentable {
    var size: CGSize
    @Binding var selectedIndex: Int
    var itemCount: Int

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIView(context: Context) -> UISegmentedControl {
        let items = (0..<itemCount).map { _ in "" }
        let control = UISegmentedControl(items: items)
        control.selectedSegmentIndex = selectedIndex

        Task { @MainActor in
            for subview in control.subviews {
                if subview is UIImageView && subview != control.subviews.last {
                    subview.alpha = 0
                }
            }
        }

        control.selectedSegmentTintColor = UIColor(Color.Material.Background.light)
        control.backgroundColor = UIColor(Color.Material.Background.dark)

        control.addTarget(
            context.coordinator,
            action: #selector(Coordinator.segmentChanged(_:)),
            for: .valueChanged
        )

        return control
    }

    func updateUIView(_ uiView: UISegmentedControl, context: Context) {
        if uiView.selectedSegmentIndex != selectedIndex {
            uiView.selectedSegmentIndex = selectedIndex
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UISegmentedControl, context: Context) -> CGSize? {
        return size
    }

    class Coordinator: NSObject {
        var parent: InteractiveSegmentedControl

        init(parent: InteractiveSegmentedControl) {
            self.parent = parent
        }

        @MainActor @objc func segmentChanged(_ control: UISegmentedControl) {
            parent.selectedIndex = control.selectedSegmentIndex
        }
    }
}
