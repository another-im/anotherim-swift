import SwiftUI

/// Words on a capsule over a list: a day over its messages, a notice in a chat, "Loading…". Floating over the
/// list it is glass; in a list's row, `inRow`, a plain wash, which costs nothing while the list scrolls.
struct KitPill: View {
    let text: String
    var systemImage: String?
    var inRow = false
    /// the words' colour, the chat's service colour when nil
    var tint: Color?

    var body: some View {
        HStack(spacing: SharedStyle.Space.x4) {
            if let systemImage {
                Image(systemName: systemImage)
                    .accessibilityHidden(true)
            }
            Text(text)
                .multilineTextAlignment(.center)
        }
        .font(SharedStyle.Fonts.footnote.weight(.medium))
        .foregroundStyle(tint ?? SharedStyle.Colors.Chat.systemText)
        .padding(SharedStyle.Label.pill)
        .background {
            if inRow {
                Capsule().fill(Color(.secondarySystemFill))
            }
        }
        .modifier(KitPillGlass(isOn: !inRow))
    }
}

private struct KitPillGlass: ViewModifier {
    let isOn: Bool

    func body(content: Content) -> some View {
        if isOn {
            content.kitGlass(in: Capsule())
        } else {
            content
        }
    }
}

/// A field to search a list: a magnifier, the words, a cross that clears them; it grows with the text. Given a
/// search mode, `isActive`, it is Telegram's search bar: taking the field turns the mode on, and while it is on
/// Cancel stands beside the field and turns it off, the words and the keyboard gone with it.
struct KitSearchField: View {
    let prompt: String
    @Binding var text: String
    /// counted up to put the keys in the field (⌘F)
    var focusRequests = 0
    var isActive: Binding<Bool>?
    var onSubmit: () -> Void = {}
    /// shift+return on a hardware keyboard, when it means something else than return
    var onShiftSubmit: (() -> Void)?

    @FocusState private var isFocused: Bool

    var body: some View {
        let isOn = isActive?.wrappedValue == true
        HStack(spacing: 0) {
            field
            if isOn {
                KitBarTextButton(title: String(localized: .globalCancel), action: cancel)
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
        .animation(.snappy(duration: SharedStyle.Motion.standard), value: isOn)
        .onChange(of: isFocused) { _, focused in
            if focused { isActive?.wrappedValue = true }
        }
        .onChange(of: isOn) { _, isOn in
            if !isOn { isFocused = false }
        }
    }

    private func cancel() {
        text = ""
        isFocused = false
        isActive?.wrappedValue = false
    }

    private var field: some View {
        HStack(spacing: SharedStyle.Space.x6) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(SharedStyle.Colors.Text.sub)
                .accessibilityHidden(true)
            TextField(prompt, text: $text)
                .font(SharedStyle.Fonts.body)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .focused($isFocused)
                .onSubmit(onSubmit)
                .onKeyPress(.return, phases: .down) { press in
                    guard let onShiftSubmit, press.modifiers.contains(.shift) else { return .ignored }
                    onShiftSubmit()
                    return .handled
                }
                .onChange(of: focusRequests) { isFocused = true }
            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                        .frame(minWidth: SharedStyle.Size.hitTarget - SharedStyle.Space.x12, minHeight: SharedStyle.Size.hitTarget - SharedStyle.Space.x12)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "Kit.search.clear", defaultValue: "Clear"))
            }
        }
        .padding(.horizontal, SharedStyle.Space.x12)
        .padding(.vertical, SharedStyle.Space.x8)
        .frame(minHeight: SharedStyle.SearchBar.fieldHeight - SharedStyle.Space.x8)
        .background(.fill.tertiary, in: Capsule())
    }
}

/// A screen with nothing to show yet: the system's own empty state, its glyph, title and line.
struct KitEmptyState<Actions: View>: View {
    let title: String
    var systemImage: String
    var message: String?
    @ViewBuilder var actions: () -> Actions

    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: systemImage)
        } description: {
            if let message { Text(message) }
        } actions: {
            actions()
        }
    }
}

extension KitEmptyState where Actions == EmptyView {
    init(title: String, systemImage: String, message: String? = nil) {
        self.init(title: title, systemImage: systemImage, message: message, actions: { EmptyView() })
    }
}
