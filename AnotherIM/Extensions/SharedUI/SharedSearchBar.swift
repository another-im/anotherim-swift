import SwiftUI

struct SharedSearchBar: View {
    @Binding var text: String

    let placeholder: String
    let cancelTitle: String
    let onCancel: @MainActor () -> Void
    /// Each change takes the keys to the field (the menu bar's ⌘F).
    let focusRequest: Int

    @FocusState private var isFocused: Bool

    init(
        text: Binding<String>,
        placeholder: String = String(localized: .globalSearch),
        cancelTitle: String = String(localized: .globalCancel),
        onCancel: @escaping @MainActor () -> Void = {},
        focusRequest: Int = 0
    ) {
        _text = text
        self.placeholder = placeholder
        self.cancelTitle = cancelTitle
        self.onCancel = onCancel
        self.focusRequest = focusRequest
    }

    var body: some View {
        HStack(spacing: SharedStyle.Spacing.halfBig) {
            fieldView
                .frame(height: SharedStyle.SearchBar.fieldHeight)
                .background(Material.ultraThinMaterial)
                .clipShape(RoundedRectangle(
                    cornerRadius: SharedStyle.SearchBar.fieldHeight / 2.0,
                    style: .continuous
                ))

            if isFocused {
                Button(cancelTitle) {
                    text = ""
                    isFocused = false
                    onCancel()
                }
                .font(SharedStyle.Fonts.body1)
                .foregroundStyle(SharedStyle.Colors.Elements.active)
                .buttonStyle(.plain)
                .transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
        .padding(.horizontal, SharedStyle.Padding.default)
        .padding(.vertical, SharedStyle.SearchBar.verticalPadding)
        .animation(.snappy(duration: 0.18), value: isFocused)
        .onChange(of: focusRequest) {
            isFocused = true
        }
    }

    private var fieldView: some View {
        HStack(spacing: SharedStyle.Spacing.halfBig) {
            Image(systemName: "magnifyingglass")
                .font(SharedStyle.Fonts.body1)
                .foregroundStyle(SharedStyle.Colors.Text.sub)

            TextField(placeholder, text: $text)
                .font(SharedStyle.Fonts.body1)
                .foregroundStyle(SharedStyle.Colors.Text.sub)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .focused($isFocused)

            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(SharedStyle.Fonts.body1)
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                        .frame(minWidth: SharedStyle.SearchBar.fieldHeight, minHeight: SharedStyle.SearchBar.fieldHeight)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "Search.clear", defaultValue: "Clear search"))
            }
        }
        .padding(.horizontal, SharedStyle.Padding.small)
    }
}
