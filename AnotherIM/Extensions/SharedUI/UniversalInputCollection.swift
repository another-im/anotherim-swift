import SwiftUI

// MARK: Public
protocol UniversalInputSelectionElement: Identifiable, Equatable, Hashable {
    var icon: Image? { get }
    var text: String? { get }
}

public enum UniversalInputCollection {
    struct TextField<T: Hashable> {
        let prompt: String
        @Binding var text: String
        var focus: FocusState<T?>.Binding
        var fieldType: T
        let contentType: UITextContentType
        let keyboardType: UIKeyboardType
        let submitLabel: SubmitLabel
        var error: Binding<String?>?
        let action: () -> Void
    }

    struct SecureField<T: Hashable> {
        let prompt: String
        @Binding var text: String
        var focus: FocusState<T?>.Binding
        var fieldType: T
        let submitLabel: SubmitLabel
        var error: Binding<String?>?
        var isNewPassword: Bool = false
        let action: () -> Void
        @State private var isSecured = true
    }

    struct DropDownMenu<T: Hashable, E: UniversalInputSelectionElement> {
        let prompt: String
        let elements: [E]
        @Binding var selected: E?
        var focus: FocusState<T?>.Binding
        var fieldType: T
    }
}

// MARK: Inputs implementations
extension UniversalInputCollection.TextField: View {
    var body: some View {
        TextField("", text: $text)
            .padding(.horizontal, SharedStyle.Input.padding)
            .focused(focus, equals: fieldType)
            .font(SharedStyle.Fonts.callout)
            .foregroundStyle(SharedStyle.Colors.Text.main)
            .autocorrectionDisabled(true)
            .autocapitalization(.none)
            .textContentType(contentType)
            .keyboardType(keyboardType)
            .submitLabel(submitLabel)
            .textSelection(.enabled)
            .onSubmit {
                action()
            }
            .modifier(UniversalInputModifier(
                prompt: prompt,
                focus: focus,
                fieldType: fieldType,
                isActive: isFilled,
                error: error
            ))
    }

    var isFilled: Bool {
        !text.isEmpty || focus.wrappedValue == fieldType
    }
}

extension UniversalInputCollection.SecureField: View {
    var body: some View {
        ZStack {
            SecureField("", text: $text)
                .opacity(isSecured ? 1 : 0)

            TextField("", text: $text)
                .opacity(isSecured ? 0 : 1)
        }
        .padding(.horizontal, SharedStyle.Input.padding)
        .focused(focus, equals: fieldType)
        .font(SharedStyle.Fonts.callout)
        .foregroundStyle(SharedStyle.Colors.Text.main)
        .autocorrectionDisabled(true)
        .textInputAutocapitalization(.never)
        .textContentType(isNewPassword ? .newPassword : .password)
        .privacySensitive(true)
        .submitLabel(submitLabel)
        .textSelection(.disabled)
        .onSubmit {
            action()
        }
        .modifier(UniversalInputModifier(
            prompt: prompt,
            focus: focus,
            fieldType: fieldType,
            isActive: isFilled,
            error: error
        ))
        .overlay(alignment: .topTrailing) {
            Button {
                isSecured.toggle()
            } label: {
                Image(systemName: isSecured ? "eye.slash.fill" : "eye")
                    .foregroundStyle(Color.gray)
                    .padding(.horizontal, SharedStyle.Input.padding)
                    .padding(.vertical, SharedStyle.Space.x16)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel(
                isSecured
                    ? String(localized: "Input.password.show", defaultValue: "Show password")
                    : String(localized: "Input.password.hide", defaultValue: "Hide password")
            )
        }
    }

    var isFilled: Bool {
        !text.isEmpty || focus.wrappedValue == fieldType
    }
}

extension UniversalInputCollection.DropDownMenu: View {
    var body: some View {
        ZStack {
            HStack {
                Text(text)
                    .font(SharedStyle.Fonts.callout)
                    .foregroundStyle(SharedStyle.Colors.Text.main)
                    .padding(.leading, SharedStyle.Input.padding)
                Spacer()
            }
            .modifier(UniversalInputModifier(
                prompt: prompt,
                focus: focus,
                fieldType: fieldType,
                isActive: selected != nil
            ))

            if !elements.isEmpty {
                Menu {
                    ForEach(elements, id: \.self.id) { element in
                        Button {
                            selected = element
                        } label: {
                            Text(element.text ?? "")
                        }
                    }
                } label: {
                    Label("", image: "")
                        .labelStyle(TitleOnlyLabelStyle())
                        .padding(.vertical)
                        .frame(height: 48)
                        .frame(maxWidth: .infinity)
                }
            }
        }
    }

    var text: String {
        if let text = selected?.text {
            return text
        } else {
            return ""
        }
    }
}

// MARK: Modifiers
private struct UniversalInputModifier<T: Hashable>: ViewModifier {
    let prompt: String
    var focus: FocusState<T?>.Binding
    var fieldType: T
    let isActive: Bool
    var promptBackground: Color?
    var isCentered: Bool?
    var error: Binding<String?>?
    var customTapAction: (() -> Void)?

    func body(content: Content) -> some View {
        VStack(alignment: .leading, spacing: SharedStyle.Space.x4) {
            ZStack {
                HStack {
                    Text(isActive ? "" : prompt)
                        .font(SharedStyle.Fonts.callout)
                        .foregroundStyle(SharedStyle.Colors.Text.placeholder)
                        .padding(SharedStyle.Input.padding)
                    Spacer()
                }
                content
                    .frame(height: 48)
            }
            .frame(height: 48)
            .background {
                ZStack {
                    RoundedRectangle(cornerRadius: SharedStyle.CornerRadius.default)
                        .foregroundStyle(SharedStyle.Colors.Background.dark)
                    RoundedRectangle(cornerRadius: SharedStyle.CornerRadius.default)
                        .stroke(error?.wrappedValue != nil ? SharedStyle.Colors.Status.red : SharedStyle.Colors.Shape.lightBorder)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture {
                if let customTapAction {
                    customTapAction()
                } else {
                    if focus.wrappedValue != fieldType {
                        focus.wrappedValue = fieldType
                    }
                }
            }

            if let error = error?.wrappedValue, !error.isEmpty {
                HStack(alignment: .top, spacing: SharedStyle.Space.x6) {
                    Image(systemName: "exclamationmark.circle.fill")
                        .imageScale(.small)
                        .foregroundStyle(SharedStyle.Colors.Status.red)

                    Text(error)
                        .font(SharedStyle.Fonts.subheadline)
                        .foregroundStyle(SharedStyle.Colors.Status.red)
                }
            }
        }
    }
}
