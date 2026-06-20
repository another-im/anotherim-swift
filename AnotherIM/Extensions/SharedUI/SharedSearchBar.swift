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

            if isFocused {
                Button(cancelTitle) {
                    text = ""
                    isFocused = false
                    onCancel()
                }
                .font(.body1)
                .foregroundStyle(Color.Material.Elements.active)
                // .buttonStyle(.plain)
                .transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
        .animation(.snappy(duration: 0.18), value: isFocused)
    }

    private var fieldView: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.body2)
                .foregroundStyle(Color.Material.Text.sub)

            TextField(placeholder, text: $text)
                .font(.body1)
                .foregroundStyle(Color.Material.Text.primaryButton)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .focused($isFocused)

            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 16, weight: .regular))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 36)
        .background(Color(.systemGray5))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}
