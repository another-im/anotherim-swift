import SwiftUI

struct SharedWheelPicker<Selection: Hashable>: View {
    private let options: [Selection]
    @Binding private var selection: Selection
    private let title: (Selection) -> String

    var body: some View {
        Picker("", selection: $selection) {
            ForEach(options, id: \.self) { option in
                Text(title(option)).tag(option)
            }
        }
        .pickerStyle(.wheel)
    }
}

extension SharedWheelPicker where Selection: CaseIterable {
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
