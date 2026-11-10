import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// What a key press in the composer does beyond typing (ChatComposerField).
enum ComposerKeyAction: Equatable {
    case send
    case paste
}

enum ComposerKeys {
    /// Return or the keypad's Enter sends, unless Shift or Option is down
    /// (a new line, as anotherim-js's `#onKeydown` and Signal have it) or
    /// an input method is still composing (its Return picks the
    /// candidate). Ctrl-V pastes as Cmd-V does: Catalyst routes only Cmd-V
    /// to paste, and the user pastes with Ctrl-V (2026-10-10).
    static func action(keyCode: UIKeyboardHIDUsage, modifiers: UIKeyModifierFlags, isComposing: Bool) -> ComposerKeyAction? {
        if keyCode == .keyboardV, modifiers.contains(.control), modifiers.isDisjoint(with: [.command, .shift, .alternate]) {
            return .paste
        }
        guard !isComposing, keyCode == .keyboardReturnOrEnter || keyCode == .keypadEnter else { return nil }
        return modifiers.isDisjoint(with: [.shift, .alternate]) ? .send : nil
    }
}

/// How a paste is taken: a file or a picture goes to the chat as an
/// attachment, the way the attachment picker hands one over; words go
/// into the text.
enum ComposerPaste {
    enum Choice: Equatable {
        case text
        /// A copied file (Finder): sent as it is.
        case file
        /// A picture's bytes under `type`, sent as `mime` (re-encoded when they differ).
        case image(type: String, mime: String)
    }

    /// For one pasteboard item's type identifiers. A file beats its name
    /// as text (Finder puts both); PNG and JPEG go as they are; TIFF (a
    /// screenshot copied on the Mac) becomes PNG, HEIC and any other
    /// picture JPEG, as the picker's camera capture is.
    static func choice(for types: [String]) -> Choice {
        let utTypes = types.compactMap { UTType($0) }
        if utTypes.contains(where: { $0.conforms(to: .fileURL) }) {
            return .file
        }
        for (type, mime) in [(UTType.png, "image/png"), (UTType.jpeg, "image/jpeg")] where utTypes.contains(type) {
            return .image(type: type.identifier, mime: mime)
        }
        if utTypes.contains(.tiff) {
            return .image(type: UTType.tiff.identifier, mime: "image/png")
        }
        if let picture = utTypes.first(where: { $0.conforms(to: .image) }) {
            return .image(type: picture.identifier, mime: "image/jpeg")
        }
        return .text
    }

    /// Whether this pasteboard holds anything that goes as an attachment.
    static func hasAttachments(_ pasteboard: UIPasteboard) -> Bool {
        pasteboard.types.contains { type in
            choice(for: [type]) != .text
        }
    }

    /// The pasteboard's files and pictures, ready for the chat; empty for words alone.
    static func attachments(from pasteboard: UIPasteboard) -> [PickedAttachment] {
        var picked: [PickedAttachment] = []
        for (index, item) in pasteboard.items.enumerated() {
            switch choice(for: Array(item.keys)) {
            case .text:
                continue

            case .file:
                let value = item[UTType.fileURL.identifier]
                let url = (value as? URL)
                    ?? (value as? Data).flatMap { URL(dataRepresentation: $0, relativeTo: nil) }
                    ?? (value as? String).flatMap { URL(string: $0) }
                if let url, let attachment = try? PickedAttachment.file(url, temporary: false) {
                    picked.append(attachment)
                }

            case let .image(type, mime):
                if let data = imageData(item[type], from: type, as: mime) {
                    let suffix = index == 0 ? "" : " \(index + 1)"
                    let ext = mime == "image/png" ? "png" : "jpg"
                    picked.append(.data(data, name: "Pasted image\(suffix).\(ext)", declaredMIME: mime))
                }
            }
        }
        return picked
    }

    private static func imageData(_ value: Any?, from type: String, as mime: String) -> Data? {
        let data = (value as? Data) ?? (value as? UIImage).flatMap { $0.pngData() }
        let sameType = (type == UTType.png.identifier && mime == "image/png") || (type == UTType.jpeg.identifier && mime == "image/jpeg")
        if sameType, value is Data { return data }
        guard let image = (value as? UIImage) ?? data.flatMap(UIImage.init(data:)) else { return nil }
        return mime == "image/png" ? image.pngData() : image.jpegData(compressionQuality: 0.9)
    }
}

/// The composer's text wherever a hardware keyboard is the rule (the Mac,
/// an iPad): a UITextView, because SwiftUI's vertical TextField is one too
/// and, on Mac Catalyst, takes Return for a new line before `.onKeyPress`
/// hears it (experimental/catalyst, 2026-10-10: "Enter should send a
/// message"), and it gives no hook for a pasted picture ("Ctrl+V for image
/// paste still does not work"). It grows with the words to `maxLines`, then
/// scrolls. The iPhone keeps SwiftUI's field (ChatScreenInputBox), whose
/// on-screen Return breaks the line.
struct ChatComposerField: UIViewRepresentable {
    @Binding var text: String
    /// Whether it has the keyboard; set here when a click gives or takes it.
    @Binding var isFocused: Bool
    let isEnabled: Bool
    var maxLines = 10
    let onSubmit: () -> Void
    /// Pasted files and pictures; nil where the chat takes no attachment (they are then not pasted).
    let onPasteAttachments: (([PickedAttachment]) -> Void)?

    /// SharedStyle.Fonts.body1's face and size, which the phone's field
    /// and the prompt over this one are drawn in: SF Rounded 18, scaled
    /// with the reader's text size.
    static var font: UIFont {
        let system = UIFont.systemFont(ofSize: 18)
        let rounded = system.fontDescriptor.withDesign(.rounded).map { UIFont(descriptor: $0, size: 18) } ?? system
        return UIFontMetrics(forTextStyle: .body).scaledFont(for: rounded)
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIView(context: Context) -> ComposerTextView {
        let view = ComposerTextView()
        view.delegate = context.coordinator
        view.font = Self.font
        view.adjustsFontForContentSizeCategory = false
        view.textColor = UIColor(resource: .Material.Text.main)
        view.tintColor = UIColor(resource: .Material.Shape.black)
        view.backgroundColor = .clear
        view.textContainerInset = .zero
        view.textContainer.lineFragmentPadding = 0
        view.isScrollEnabled = false
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        view.setContentHuggingPriority(.defaultLow, for: .horizontal)
        return view
    }

    func updateUIView(_ view: ComposerTextView, context: Context) {
        context.coordinator.parent = self
        view.onSubmit = onSubmit
        view.onPasteAttachments = onPasteAttachments
        if view.text != text {
            view.text = text
        }
        view.isEditable = isEnabled
        view.isSelectable = isEnabled
        // The keyboard follows `isFocused`, after this pass: a view is
        // asked to take it only once it is in a window.
        if isFocused != view.isFirstResponder {
            let wants = isFocused
            DispatchQueue.main.async { [weak view] in
                guard let view, view.window != nil, wants != view.isFirstResponder else { return }
                if wants {
                    view.becomeFirstResponder()
                } else {
                    view.resignFirstResponder()
                }
            }
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView view: ComposerTextView, context _: Context) -> CGSize? {
        let width = proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? 240
        let lineHeight = (view.font ?? Self.font).lineHeight
        let fitting = view.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height
        let tallest = ceil(lineHeight * CGFloat(maxLines))
        let scrolls = fitting > tallest
        if view.isScrollEnabled != scrolls {
            view.isScrollEnabled = scrolls
        }
        return CGSize(width: width, height: min(max(ceil(fitting), ceil(lineHeight)), tallest))
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: ChatComposerField

        init(parent: ChatComposerField) {
            self.parent = parent
        }

        func textViewDidChange(_ textView: UITextView) {
            if parent.text != textView.text {
                parent.text = textView.text
            }
            textView.invalidateIntrinsicContentSize()
        }

        func textViewDidBeginEditing(_: UITextView) {
            if !parent.isFocused {
                parent.isFocused = true
            }
        }

        func textViewDidEndEditing(_: UITextView) {
            if parent.isFocused {
                parent.isFocused = false
            }
        }
    }
}

/// The text view under ChatComposerField: Return sends and Ctrl-V pastes
/// (ComposerKeys); Shift-Return breaks the line as any text view does; a
/// pasted file or picture goes to the chat (ComposerPaste).
final class ComposerTextView: UITextView {
    var onSubmit: () -> Void = {}
    var onPasteAttachments: (([PickedAttachment]) -> Void)?
    /// The presses taken here, so their ends are not passed on either.
    private var taken: Set<UIPress> = []

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        var rest = presses
        for press in presses {
            guard let key = press.key,
                  let action = ComposerKeys.action(keyCode: key.keyCode, modifiers: key.modifierFlags, isComposing: markedTextRange != nil)
            else { continue }
            rest.remove(press)
            taken.insert(press)
            switch action {
            case .send:
                onSubmit()

            case .paste:
                if canPerformAction(#selector(paste(_:)), withSender: nil) {
                    paste(nil)
                }
            }
        }
        if !rest.isEmpty {
            super.pressesBegan(rest, with: event)
        }
    }

    override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        let rest = presses.subtracting(taken)
        taken.subtract(presses)
        if !rest.isEmpty {
            super.pressesEnded(rest, with: event)
        }
    }

    override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        let rest = presses.subtracting(taken)
        taken.subtract(presses)
        if !rest.isEmpty {
            super.pressesCancelled(rest, with: event)
        }
    }

    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        if action == #selector(paste(_:)), onPasteAttachments != nil, ComposerPaste.hasAttachments(.general) {
            return isEditable
        }
        return super.canPerformAction(action, withSender: sender)
    }

    override func paste(_ sender: Any?) {
        if let onPasteAttachments, ComposerPaste.hasAttachments(.general) {
            let attachments = ComposerPaste.attachments(from: .general)
            if !attachments.isEmpty {
                onPasteAttachments(attachments)
                return
            }
        }
        super.paste(sender)
    }
}
