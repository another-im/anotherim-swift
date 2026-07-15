import SwiftUI

struct SharedSearchBar: View {
    @Binding var text: String

    let placeholder: String
    let cancelTitle: String
    let onCancel: @MainActor () -> Void

    @FocusState private var isFocused: Bool

    init(
        text: Binding<String>,
        placeholder: String = L10n.Global.search,
        cancelTitle: String = L10n.Global.cancel,
        onCancel: @escaping @MainActor () -> Void = {}
    ) {
        _text = text
        self.placeholder = placeholder
        self.cancelTitle = cancelTitle
        self.onCancel = onCancel
    }

    var body: some View {
        HStack(spacing: UIConstants.Spacing.halfBig) {
            fieldView
                .frame(height: UIConstants.SearchBar.fieldHeight)
                .background(Material.ultraThinMaterial)
                .clipShape(RoundedRectangle(
                    cornerRadius: UIConstants.SearchBar.fieldHeight / 2.0,
                    style: .continuous
                ))

            if isFocused {
                Button(cancelTitle) {
                    text = ""
                    isFocused = false
                    onCancel()
                }
                .font(.body1)
                .foregroundStyle(Color.Material.Elements.active)
                .buttonStyle(.plain)
                .transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
        .padding(.horizontal, UIConstants.Padding.default)
        .padding(.vertical, UIConstants.Padding.medium)
        .animation(.snappy(duration: 0.18), value: isFocused)
    }

    private var fieldView: some View {
        HStack(spacing: UIConstants.Spacing.halfBig) {
            Image(systemName: "magnifyingglass")
                .font(.body1)
                .foregroundStyle(Color.Material.Text.sub)

            TextField(placeholder, text: $text)
                .font(.body1)
                .foregroundStyle(Color.Material.Text.sub)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .focused($isFocused)

            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.body1)
                        .foregroundStyle(Color.Material.Text.sub)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, UIConstants.Padding.small)
    }
}
