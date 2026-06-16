import SwiftUI

struct AuthInputField<Field: Hashable>: View {
    let header: String
    let prompt: String
    @Binding var text: String
    var focus: FocusState<Field?>.Binding
    let field: Field
    let contentType: UITextContentType?
    let keyboardType: UIKeyboardType
    let submitLabel: SubmitLabel
    let isSecure: Bool
    let action: () -> Void

    @State private var isRevealed = false

    var body: some View {
        VStack(spacing: UIConstants.inputPadding) {
            HStack(spacing: 0) {
                Text(header)
                    .font(.body2semibold)
                    .foregroundStyle(Color.Material.Text.main)
                    .frame(alignment: .leading)
                Spacer()
            }

            ZStack(alignment: .trailing) {
                ZStack(alignment: .leading) {
                    if text.isEmpty {
                        Text(prompt)
                            .font(.body2)
                            .foregroundStyle(Color.Material.Text.placeholder)
                            .padding(UIConstants.inputPadding)
                    }

                    inputView
                        .padding(.horizontal, UIConstants.inputPadding)
                }
                .frame(height: 48)
                .background {
                    RoundedRectangle(cornerRadius: UIConstants.defaultCornerRadius)
                        .foregroundStyle(Color.Material.Background.dark)
                    RoundedRectangle(cornerRadius: UIConstants.defaultCornerRadius)
                        .stroke(Color.Material.Shape.lightBorder)
                }
                .contentShape(Rectangle())
                .onTapGesture {
                    focus.wrappedValue = field
                }

                if isSecure {
                    Button {
                        isRevealed.toggle()
                    } label: {
                        Image(systemName: isRevealed ? "eye" : "eye.slash.fill")
                            .foregroundStyle(Color.gray)
                            .padding(.horizontal, UIConstants.inputPadding)
                            .padding(.vertical, 14)
                            .contentShape(Rectangle())
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var inputView: some View {
        if isSecure && !isRevealed {
            SecureField("", text: $text)
                .focused(focus, equals: field)
                .textContentType(contentType)
                .privacySensitive(true)
                .submitLabel(submitLabel)
                .onSubmit(action)
        } else {
            TextField("", text: $text)
                .focused(focus, equals: field)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled(true)
                .textContentType(contentType)
                .keyboardType(keyboardType)
                .submitLabel(submitLabel)
                .onSubmit(action)
        }
    }
}
