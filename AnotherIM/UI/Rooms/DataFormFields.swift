import SwiftUI
import UIKit

/// Every field of a XEP-0004 form as form rows, the answers kept as `var` → values: a group's More settings, a
/// CAPTCHA, a gateway's steps. A switch for a yes or no, the system's menu for one of several, switches for some of
/// several, a field with its name over it for words; a field's description under it, a picture by its `cid`.
struct DataFormFieldsView: View {
    let fields: [DataFormField]
    @Binding var values: [String: [String]]
    /// CAPTCHA pictures by `cid`
    var images: [String: UIImage] = [:]

    var body: some View {
        ForEach(fields.filter { !$0.isHidden && !$0.variable.isEmpty || $0.type == "fixed" }) { field in
            VStack(alignment: .leading, spacing: SharedStyle.Space.x4) {
                if !field.mediaCID.isEmpty, let image = images[field.mediaCID] {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: .infinity, maxHeight: 120)
                        .accessibilityLabel(Self.title(field))
                }
                fieldView(field)
                if !field.description.isEmpty, field.type != "boolean" {
                    KitSectionNote(text: field.description)
                }
            }
        }
    }

    static func title(_ field: DataFormField) -> String {
        field.label.isEmpty ? field.variable : field.label
    }

    @ViewBuilder
    private func fieldView(_ field: DataFormField) -> some View {
        let title = Self.title(field)
        switch field.type {
        case "fixed":
            Text(field.values.joined(separator: "\n"))
                .font(SharedStyle.Fonts.subheadline)
                .foregroundStyle(SharedStyle.Colors.Text.sub)

        case "boolean":
            KitToggleRow(title: title, subtitle: field.description.isEmpty ? nil : field.description, isOn: Binding(
                get: { RoomConfigForm.booleanWord(values[field.variable]?.first ?? "0") == "1" },
                set: { values[field.variable] = [$0 ? "1" : "0"] }
            ))

        case "list-single":
            let selection = values[field.variable]?.first ?? ""
            KitPickerRow(
                title: title,
                value: field.options.first { $0.value == selection }.map(Self.optionTitle) ?? selection,
                selection: Binding(get: { selection }, set: { values[field.variable] = [$0] }),
                leading: { EmptyView() },
                options: {
                    ForEach(field.options, id: \.value) { option in
                        Text(Self.optionTitle(option)).tag(option.value)
                    }
                }
            )

        case "list-multi":
            VStack(alignment: .leading, spacing: SharedStyle.Space.x4) {
                fieldName(title)
                ForEach(field.options, id: \.value) { option in
                    Toggle(Self.optionTitle(option), isOn: Binding(
                        get: { values[field.variable]?.contains(option.value) ?? false },
                        set: { on in
                            var chosen = values[field.variable] ?? []
                            chosen.removeAll { $0 == option.value }
                            if on { chosen.append(option.value) }
                            values[field.variable] = chosen
                        }
                    ))
                    .font(SharedStyle.Fonts.body)
                }
            }

        case "text-multi", "jid-multi":
            VStack(alignment: .leading, spacing: SharedStyle.Space.x2) {
                fieldName(title)
                TextField(title, text: Binding(
                    get: { (values[field.variable] ?? []).joined(separator: "\n") },
                    set: { values[field.variable] = $0.split(whereSeparator: \.isNewline).map(String.init) }
                ), axis: .vertical)
                .lineLimit(1...6)
                .textInputAutocapitalization(.never)
                .font(SharedStyle.Fonts.body)
            }

        case "text-private":
            VStack(alignment: .leading, spacing: SharedStyle.Space.x2) {
                fieldName(title)
                SecureField(title, text: single(field))
                    .font(SharedStyle.Fonts.body)
            }

        default:
            VStack(alignment: .leading, spacing: SharedStyle.Space.x2) {
                fieldName(title)
                TextField(title, text: single(field))
                    .textInputAutocapitalization(field.type == "jid-single" ? .never : .sentences)
                    .autocorrectionDisabled(field.type == "jid-single")
                    .font(SharedStyle.Fonts.body)
            }
        }
    }

    private func fieldName(_ title: String) -> some View {
        Text(title)
            .font(SharedStyle.Fonts.subheadline)
            .foregroundStyle(SharedStyle.Colors.Text.sub)
    }

    private static func optionTitle(_ option: DataFormOption) -> String {
        option.label.isEmpty ? option.value : option.label
    }

    private func single(_ field: DataFormField) -> Binding<String> {
        Binding(
            get: { values[field.variable]?.first ?? "" },
            set: { values[field.variable] = [$0] }
        )
    }

    /// a form's current answers, as its fields carry them
    static func initialValues(_ form: DataForm) -> [String: [String]] {
        var out: [String: [String]] = [:]
        for field in form.fields where !field.variable.isEmpty {
            out[field.variable] = field.values
        }
        return out
    }
}

/// A group's CAPTCHA (XEP-0158) as a form sheet: the service's words, its form with its pictures, Cancel and Send.
struct RoomCaptchaSheet: View {
    @Environment(\.dismiss) private var dismiss
    let challenge: TackyTypes.CaptchaChallengeEvent
    let onAnswer: (TackyArgs) -> Void
    let onCancel: () -> Void

    @State private var values: [String: [String]] = [:]

    private var form: DataForm { DataForm(challenge.form.raw) }

    var body: some View {
        KitFormSheet(
            title: String(localized: "Rooms.captcha.title", defaultValue: "Prove you are human"),
            confirmTitle: String(localized: "Rooms.captcha.send", defaultValue: "Send"),
            onCancel: {
                onCancel()
                dismiss()
            },
            onConfirm: send,
            content: {
                if !challenge.text.isEmpty {
                    Section {
                        Text(challenge.text)
                            .font(SharedStyle.Fonts.body)
                    }
                }
                Section {
                    DataFormFieldsView(fields: form.fields, values: $values, images: images)
                }
            }
        )
        .onAppear { values = DataFormFieldsView.initialValues(form) }
    }

    private func send() {
        var args: TackyArgs = [:]
        for field in form.fields where !field.variable.isEmpty && !field.isHidden {
            let answer = values[field.variable] ?? []
            args[field.variable] = field.isMulti ? .array(answer.map(JSONValue.string)) : .string(answer.first ?? "")
        }
        onAnswer(args)
    }

    private var images: [String: UIImage] {
        var out: [String: UIImage] = [:]
        for (cid, media) in challenge.media {
            // the service's picture, never decoded past what the form draws
            if let base64 = media.data,
               let data = Data(base64Encoded: base64, options: .ignoreUnknownCharacters),
               let image = PeerImageDecoder.image(from: data, maxPixelSize: 600, limit: .small) {
                out[cid] = image
            }
        }
        return out
    }
}
