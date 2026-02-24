import SwiftUI

struct SharedMenuPicker<Selection: Hashable>: View {
    private let options: [Selection]
    @Binding private var selection: Selection
    private let title: (Selection) -> String

    init(
        options: [Selection],
        selection: Binding<Selection>,
        title: @escaping (Selection) -> String
    ) {
        self.options = options
        self._selection = selection
        self.title = title
    }

    var body: some View {
        Menu {
            Picker("", selection: $selection) {
                ForEach(options, id: \.self) { option in
                    Text(title(option)).tag(option)
                }
            }
        } label: {
            HStack(spacing: UIConstants.smallSpacing) {
                Text(title(selection))
                    .font(.body2)

                Image(systemName: "chevron.down")
                    .imageScale(.small)
            }
            .foregroundStyle(Color.Material.Text.sub)
        }
    }
}

extension SharedMenuPicker where Selection: CaseIterable {
    init(
        selection: Binding<Selection>,
        title: @escaping (Selection) -> String
    ) {
        self.init(
            options: Array(Selection.allCases),
            selection: selection,
            title: title
        )
    }
}
