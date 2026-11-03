import AnotherDesign
import SwiftUI

/// A list's filters as WhatsApp's and Telegram's: capsules in a row under
/// the large title, from the leading edge, scrolling sideways when they do
/// not fit; the chosen one filled in the accent, the others plain. A phone's;
/// the Mac keeps its filter in the toolbar.
public struct FilterChips<Value: Hashable>: View {
    public struct Option {
        let value: Value
        let label: Text
        let id: String

        /// `id`: the chip's accessibility identifier.
        public init(_ value: Value, _ label: Text, id: String) {
            (self.value, self.label, self.id) = (value, label, id)
        }
    }

    @Binding var selection: Value
    let options: [Option]

    public init(selection: Binding<Value>, options: [Option]) {
        _selection = selection
        self.options = options
    }

    public var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: Space.small) {
                ForEach(options, id: \.id) { option in
                    chip(option)
                }
            }
        }
        .scrollIndicators(.hidden)
        .buttonBorderShape(.capsule)
        .tint(.accent)
    }

    @ViewBuilder
    private func chip(_ option: Option) -> some View {
        let button = Button { selection = option.value } label: { option.label }
        Group {
            if option.value == selection {
                button.prominentButton()
            } else {
                // The grey fill, as DecisionButtons' Decline: an accent-tinted one would read as chosen too.
                button.buttonStyle(.bordered).tint(.secondary).foregroundStyle(.primary)
            }
        }
        .accessibilityAddTraits(option.value == selection ? .isSelected : [])
        .accessibilityIdentifier(option.id)
    }
}

#Preview("Filter chips") {
    @Previewable @State var selection = 0
    FilterChips(selection: $selection, options: [
        .init(0, Text(verbatim: "All"), id: "all"),
        .init(1, Text(verbatim: "Unread"), id: "unread"),
        .init(2, Text(verbatim: "Groups"), id: "groups")
    ])
    .padding()
}
