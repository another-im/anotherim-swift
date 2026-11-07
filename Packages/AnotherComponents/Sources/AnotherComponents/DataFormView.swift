import AnotherFormat
import SwiftUI

/// The rows of an XEP-0004 form inside a `Form`, a control per field type
/// as anotherim-js and the Qt client draw them: prose for `fixed`, a switch
/// for `boolean`, one value per line for the multi texts, a menu or
/// switches for lists, a secure field for `text-private`. A CAPTCHA's
/// picture sits above its field. Answers are a list of strings per field.
public struct DataFormView: View {
    let fields: [FormField]
    @Binding var answers: [String: [String]]

    public init(fields: [FormField], answers: Binding<[String: [String]]>) {
        self.fields = fields
        _answers = answers
    }

    public var body: some View {
        ForEach(fields) { field in
            if let media = field.media, let image = Image(data: media) {
                image.resizable().scaledToFit().frame(maxHeight: 120)
                    .accessibilityLabel(Text(verbatim: field.label))
            }
            control(field)
            if !field.description.isEmpty {
                Text(verbatim: field.description).font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private func control(_ field: FormField) -> some View {
        switch field.kind {
        case .hidden:
            EmptyView()

        case .fixed:
            Text(verbatim: ([field.label] + field.values).filter { !$0.isEmpty }.joined(separator: "\n"))

        case .boolean:
            Toggle(isOn: Binding(
                get: { ["1", "true"].contains(first(field)) },
                set: { answers[field.variable] = [$0 ? "1" : "0"] }
            )) { label(field) }

        case .textMulti, .jidMulti:
            TextField(text: Binding(
                get: { (answers[field.variable] ?? []).joined(separator: "\n") },
                set: { answers[field.variable] = $0.split(separator: "\n", omittingEmptySubsequences: false).map(String.init) }
            ), prompt: field.kind == .jidMulti ? Text("one address per line", bundle: .module) : nil, axis: .vertical) { label(field) }
            .lineLimit(3...8)

        case .listSingle:
            Picker(selection: Binding(get: { first(field) }, set: { answers[field.variable] = [$0] })) {
                if !field.options.contains(where: { $0.value == first(field) }) {
                    Text(verbatim: "").tag(first(field))
                }
                ForEach(field.options, id: \.self) { option in
                    Text(verbatim: option.label.isEmpty ? option.value : option.label).tag(option.value)
                }
            } label: {
                label(field)
            }

        case .listMulti:
            Section {
                ForEach(field.options, id: \.self) { option in
                    Toggle(isOn: Binding(
                        get: { answers[field.variable]?.contains(option.value) ?? false },
                        set: { on in
                            var values = answers[field.variable] ?? []
                            values.removeAll { $0 == option.value }
                            if on { values.append(option.value) }
                            answers[field.variable] = values
                        }
                    )) { Text(verbatim: option.label.isEmpty ? option.value : option.label) }
                }
            } header: {
                label(field)
            }

        case .textPrivate:
            SecureField(text: text(field), prompt: label(field)) { label(field) }
                .textContentType(.newPassword)

        case .jidSingle, .text:
            #if os(iOS)
            // A field the server filled (a room's settings) keeps its name in
            // sight: a phone's form shows a field's label only as its prompt.
            if field.values.isEmpty {
                textField(field)
            } else {
                LabeledContent { textField(field).multilineTextAlignment(.trailing) } label: { label(field) }
            }
            #else
            textField(field)
            #endif
        }
    }

    private func textField(_ field: FormField) -> some View {
        TextField(text: text(field), prompt: label(field)) { label(field) }
            .autocorrectionDisabled()
            #if os(iOS)
            .textInputAutocapitalization(.never)
            .keyboardType(field.kind == .jidSingle ? .emailAddress : .default)
            .textContentType(field.variable == "username" ? .username : nil)
            #endif
    }

    private func first(_ field: FormField) -> String {
        answers[field.variable]?.first ?? ""
    }

    private func text(_ field: FormField) -> Binding<String> {
        Binding(get: { first(field) }, set: { answers[field.variable] = [$0] })
    }

    private func label(_ field: FormField) -> Text {
        Text(verbatim: (field.label.isEmpty ? field.variable : field.label) + (field.required ? " *" : ""))
    }
}
