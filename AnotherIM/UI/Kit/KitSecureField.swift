import SwiftUI

/// A password's field with the eye at its trailing edge: hidden dots until the eye shows the words, which keep
/// their place and the keys. Each field has its own eye.
struct KitSecureField<Focus: Hashable>: View {
    let prompt: String
    @Binding var text: String
    var contentType: UITextContentType = .password
    var focus: FocusState<Focus?>.Binding
    let id: Focus
    var submitLabel: SubmitLabel = .next
    var onSubmit: () -> Void = {}

    @State private var isRevealed = false
    /// the dots back over words typed while they showed: ios empties a password field at its first key after it
    /// takes the keys again, so that key goes after the words instead
    @State private var resumes = false

    var body: some View {
        HStack(spacing: SharedStyle.Space.x8) {
            field
                .font(SharedStyle.Fonts.body)
                .textContentType(contentType)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .focused(focus, equals: id)
                .submitLabel(submitLabel)
                .onSubmit(onSubmit)
            Button(action: toggle) {
                Image(systemName: isRevealed ? "eye.slash" : "eye")
                    .font(SharedStyle.Fonts.body)
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
                    .frame(minWidth: SharedStyle.Size.hitTarget, minHeight: SharedStyle.Size.hitTarget)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            // the hit area reaches into the row's margins, the row keeps a text field's height
            .padding(.vertical, -SharedStyle.Space.x12)
            .padding(.trailing, -SharedStyle.Space.x8)
            .accessibilityLabel(isRevealed
                ? String(localized: "Input.password.hide", defaultValue: "Hide password")
                : String(localized: "Input.password.show", defaultValue: "Show password"))
        }
    }

    @ViewBuilder private var field: some View {
        if isRevealed {
            TextField(prompt, text: $text)
        } else {
            SecureField(prompt, text: Binding(get: { text }, set: take))
        }
    }

    /// the field drawn anew takes the keys back the turn after, where they were
    private func toggle() {
        let hadKeys = focus.wrappedValue == id
        isRevealed.toggle()
        guard hadKeys else { return }
        resumes = !isRevealed && !text.isEmpty
        Task { @MainActor in focus.wrappedValue = id }
    }

    private func take(_ new: String) {
        defer { resumes = false }
        text = resumes ? KitSecureField.resumed(text, new) : new
    }

    /// what the first change after the dots came back means: a key that emptied the field adds itself, a delete
    /// that emptied it takes the last letter
    nonisolated static func resumed(_ old: String, _ new: String) -> String {
        if new.isEmpty { return String(old.dropLast()) }
        return new.hasPrefix(old) ? new : old + new
    }
}
