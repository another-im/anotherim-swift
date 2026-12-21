import ImageIO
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

    /// The Returns ComposerTextView's key commands send on: alone, with
    /// Ctrl, and with Cmd.
    static let sendModifiers: [UIKeyModifierFlags] = [[], .control, .command]

    /// the returns its key commands break the line on; without commands of
    /// their own uikit gave them to plain return's, which sent
    static let newLineModifiers: [UIKeyModifierFlags] = [.shift, .alternate]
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
    /// Its types alone are looked at, nothing is read: the Mac asks this
    /// on every check of Edit > Paste.
    static func hasAttachments(_ pasteboard: UIPasteboard) -> Bool {
        pasteboard.types.contains { type in
            choice(for: [type]) != .text
        }
    }

    /// One pasteboard item taken as an attachment, before it is made one.
    enum Pasted: Equatable, Sendable {
        case file(URL)
        /// A picture's bytes as they were copied, under `type`, to go as `mime`; `index` is the item's.
        case image(Data, type: String, mime: String, index: Int)
    }

    /// The pasteboard's files and pictures, one representation read per
    /// item: the file's URL or the one picture type `choice` picks; empty
    /// for words alone. Never the pasteboard's `items`, which reads every
    /// representation of every item: on the Mac each is made on demand by
    /// the app that copied it (a Finder file's icon, a picture as TIFF,
    /// PDF and every other type the system can convert it to, a promised
    /// file written out), and a Cmd-V of a picture or a file hung the
    /// whole computer (2026-11-11).
    static func pasted(from pasteboard: UIPasteboard) -> [Pasted] {
        let count = pasteboard.numberOfItems
        guard count > 0, let typesByItem = pasteboard.types(forItemSet: IndexSet(integersIn: 0 ..< count)) else { return [] }
        let choices = typesByItem.map(choice(for:))
        // finder puts each copied file's icon beside it, as an item of its own
        let hasFiles = choices.contains(.file)
        var pasted: [Pasted] = []
        for (index, choice) in choices.enumerated() {
            let item = IndexSet(integer: index)
            switch choice {
            case .text:
                continue

            case .file:
                let data = pasteboard.data(forPasteboardType: UTType.fileURL.identifier, inItemSet: item)?.first
                if let url = data.flatMap({ URL(dataRepresentation: $0, relativeTo: nil) }), url.isFileURL {
                    // Finder copies a file reference (file:///.file/id=…).
                    pasted.append(.file((url as NSURL).filePathURL ?? url))
                }

            case let .image(type, mime):
                if !hasFiles, let data = pasteboard.data(forPasteboardType: type, inItemSet: item)?.first, !data.isEmpty {
                    pasted.append(.image(data, type: type, mime: mime, index: index))
                }
            }
        }
        return pasted
    }

    /// The pasted files and pictures, ready for the chat. A picture not
    /// in the type it goes as is converted by ImageIO, decoded once and
    /// never drawn: it may be a 6000-by-4000 photo. Meant for a background
    /// task.
    static func attachments(from pasted: [Pasted]) -> [PickedAttachment] {
        pasted.compactMap { item in
            switch item {
            case let .file(url):
                return try? PickedAttachment.file(url, temporary: false)

            case let .image(data, type, mime, index):
                guard let converted = imageData(data, from: type, as: mime) else { return nil }
                let suffix = index == 0 ? "" : " \(index + 1)"
                let ext = mime == "image/png" ? "png" : "jpg"
                return .data(converted, name: "Pasted image\(suffix).\(ext)", declaredMIME: mime)
            }
        }
    }

    static func imageData(_ data: Data, from type: String, as mime: String) -> Data? {
        let target = mime == "image/png" ? UTType.png : UTType.jpeg
        if type == target.identifier { return data }
        let output = NSMutableData()
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              CGImageSourceGetCount(source) > 0,
              let destination = CGImageDestinationCreateWithData(output, target.identifier as CFString, 1, nil)
        else { return nil }
        let properties = target == .jpeg ? [kCGImageDestinationLossyCompressionQuality: PhotoAttachmentImport.jpegQuality] as CFDictionary : nil
        CGImageDestinationAddImageFromSource(destination, source, 0, properties)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return output as Data
    }
}

/// The composer's text on every device: a UITextView, because SwiftUI's
/// vertical TextField, on Mac Catalyst, takes Return for a new line before
/// `.onKeyPress` hears it (experimental/catalyst, 2026-10-10: "Enter should
/// send a message"), and gives no hook for a pasted picture. It grows with
/// the words to `maxLines`, then scrolls. A hardware Return sends; the
/// on-screen one breaks the line.
struct ChatComposerField: UIViewRepresentable {
    @Binding var text: String
    /// Whether it has the keyboard; set here when a click gives or takes it.
    @Binding var isFocused: Bool
    let isEnabled: Bool
    var maxLines = 10
    let onSubmit: () -> Void
    /// Pasted files and pictures; nil where the chat takes no attachment (they are then not pasted).
    let onPasteAttachments: (([PickedAttachment]) -> Void)?
    /// files dropped on the field, as on the rest of the chat; nil where it takes none
    var onDropFiles: (([NSItemProvider]) -> Void)?
    /// room kept clear at the start of the first line alone, for the sender's picture; the lines under it run the whole width
    var firstLineIndent: CGFloat = 0
    /// how far the words are scrolled, for what is drawn over the first line
    var onScroll: ((CGFloat) -> Void)?

    /// SharedStyle.Fonts.composer for UIKit, which the prompt over the field
    /// is drawn in too, at the reader's text size.
    static var font: UIFont {
        SharedStyle.Fonts.composerUIFont
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIView(context: Context) -> ComposerTextView {
        let view = ComposerTextView()
        view.delegate = context.coordinator
        view.textDropDelegate = view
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
        // The text size changed in the settings (read here, so observed).
        if view.font != Self.font {
            view.font = Self.font
        }
        view.onSubmit = onSubmit
        view.onPasteAttachments = onPasteAttachments
        view.onDropFiles = onDropFiles
        view.onStepChat = context.environment.stepChat
        if view.text != text {
            view.text = text
            view.keepFirstLineClear()
        }
        context.coordinator.agreed = text
        if view.firstLineIndent != firstLineIndent {
            view.firstLineIndent = firstLineIndent
            view.invalidateIntrinsicContentSize()
        }
        view.isEditable = isEnabled
        view.isSelectable = isEnabled
        // The keyboard follows `isFocused` when the screen changes it, after
        // this pass: a view is asked to take it only once it is in a window.
        // Not whenever the two differ: on the Mac a click makes the view
        // first responder and a pass runs before textViewDidBeginEditing
        // sets `isFocused`, and the resign that pass asked for took the
        // keys back from every click (2026-11-12, after a pasted picture:
        // "it beeps and I can't type"). The binding is read again when the
        // ask is carried out, so a click in between wins.
        let coordinator = context.coordinator
        if isFocused != coordinator.askedFocus {
            coordinator.askedFocus = isFocused
            DispatchQueue.main.async { [weak view, weak coordinator] in
                guard let view, let coordinator else { return }
                let wants = coordinator.parent.isFocused
                guard wants == coordinator.askedFocus else { return }
                // A chat opened at launch asks before its field is in a
                // window: the field takes the keys once it is in one.
                view.focusesInWindow = wants && view.window == nil
                guard view.window != nil, wants != view.isFirstResponder else { return }
                if wants {
                    view.becomeFirstResponder()
                } else {
                    view.resignFirstResponder()
                }
            }
        }
    }

    /// the view's words after a key; when the binding moved on since the two last agreed and the view was not told
    /// yet (a send emptied it, the next key came before the screen's pass), the binding's and what was typed since.
    /// typed at the end it goes after the binding's; typed elsewhere it is kept only when the binding was emptied
    static func words(typed: String, agreed: String, bound: String) -> String {
        guard bound != agreed else { return typed }
        if typed.hasPrefix(agreed) {
            return bound + typed.dropFirst(agreed.count)
        }
        guard bound.isEmpty else { return bound }
        let typed = Array(typed)
        let agreed = Array(agreed)
        let head = zip(typed, agreed).prefix { $0 == $1 }.count
        let tail = zip(typed.reversed(), agreed.reversed()).prefix { $0 == $1 }.count
        return String(typed[head ..< typed.count - min(tail, min(typed.count, agreed.count) - head)])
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
        /// `isFocused` as last carried to the view, or as the view last
        /// reported it: what a change of the binding is measured against.
        var askedFocus = false
        /// the words the view and the binding last both held
        var agreed = ""

        init(parent: ChatComposerField) {
            self.parent = parent
        }

        func textViewDidChange(_ textView: UITextView) {
            let words = ChatComposerField.words(typed: textView.text ?? "", agreed: agreed, bound: parent.text)
            if textView.text != words {
                textView.text = words
            }
            if parent.text != words {
                parent.text = words
            }
            if parent.text == words {
                agreed = words
            }
            (textView as? ComposerTextView)?.keepFirstLineClear()
            textView.invalidateIntrinsicContentSize()
        }

        func scrollViewDidScroll(_ scrollView: UIScrollView) {
            parent.onScroll?(max(0, scrollView.contentOffset.y))
        }

        func textViewDidBeginEditing(_: UITextView) {
            askedFocus = true
            if !parent.isFocused {
                parent.isFocused = true
            }
        }

        func textViewDidEndEditing(_: UITextView) {
            askedFocus = false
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
    var onDropFiles: (([NSItemProvider]) -> Void)?
    /// Next and Previous Chat, while the window has the list beside the chat.
    var onStepChat: (@MainActor (Int) -> Void)?
    /// Where a paste comes from: the general pasteboard but in tests.
    var pasteboard = UIPasteboard.general
    /// The presses taken here, so their ends are not passed on either.
    private var taken: Set<UIPress> = []
    /// Asked for the keys before it was in a window: taken on arrival.
    var focusesInWindow = false
    var firstLineIndent: CGFloat = 0 {
        didSet { keepFirstLineClear() }
    }

    /// the first line starts past `firstLineIndent`, the lines under it at the edge. an empty view's caret
    /// minds no exclusion path, so while empty the whole text is moved in instead
    func keepFirstLineClear() {
        let isEmpty = text.isEmpty
        let inset = isEmpty ? firstLineIndent : 0
        if textContainerInset.left != inset {
            textContainerInset.left = inset
        }
        let clear = isEmpty || firstLineIndent <= 0
            ? []
            : [UIBezierPath(rect: CGRect(x: 0, y: 0, width: firstLineIndent, height: 1))]
        if textContainer.exclusionPaths.map(\.bounds) != clear.map(\.bounds) {
            textContainer.exclusionPaths = clear
        }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard window != nil, focusesInWindow else { return }
        focusesInWindow = false
        becomeFirstResponder()
    }

    /// Return and Ctrl-Return send ahead of the text system: on a Mac the
    /// text input context inserts a plain Return's new line before
    /// `pressesBegan` hears it, so only Cmd-Return reached ComposerKeys
    /// (the user, 2026-11-12: "neither Enter or Ctrl+Enter sending ... in
    /// desktop default behaviour it should be just Enter"). Shift- and
    /// Option-Return break the line by commands of their own; none while
    /// an input method composes, whose Return picks the candidate.
    override var keyCommands: [UIKeyCommand]? {
        guard markedTextRange == nil else { return super.keyCommands }
        let sends = ComposerKeys.sendModifiers.map { modifiers in
            UIKeyCommand(input: "\r", modifierFlags: modifiers, action: #selector(sendFromKeyCommand))
        }
        let newLines = ComposerKeys.newLineModifiers.map { modifiers in
            UIKeyCommand(input: "\r", modifierFlags: modifiers, action: #selector(newLineFromKeyCommand))
        }
        for command in sends + newLines {
            command.wantsPriorityOverSystemBehavior = true
        }
        return sends + newLines + stepCommands + (super.keyCommands ?? [])
    }

    /// ⌃Tab and ⌃⇧Tab go to the next and the previous chat from here too,
    /// as the Window menu's items (`MainCommands`) do elsewhere: ahead of
    /// the text system, which would otherwise have them for the text.
    private var stepCommands: [UIKeyCommand] {
        guard onStepChat != nil else { return [] }
        return [
            UIKeyCommand(input: "\t", modifierFlags: .control, action: #selector(nextChatFromKeyCommand)),
            UIKeyCommand(input: "\t", modifierFlags: [.control, .shift], action: #selector(previousChatFromKeyCommand))
        ].map { command in
            command.wantsPriorityOverSystemBehavior = true
            return command
        }
    }

    @objc private func sendFromKeyCommand() {
        onSubmit()
    }

    @objc private func newLineFromKeyCommand() {
        insertText("\n")
    }

    @objc private func nextChatFromKeyCommand() {
        onStepChat?(1)
    }

    @objc private func previousChatFromKeyCommand() {
        onStepChat?(-1)
    }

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
        if action == #selector(paste(_:)), onPasteAttachments != nil, ComposerPaste.hasAttachments(pasteboard) {
            return isEditable
        }
        return super.canPerformAction(action, withSender: sender)
    }

    /// A file or a picture is read here, its one representation, and made
    /// an attachment off the main thread; words paste as in any text view.
    override func paste(_ sender: Any?) {
        guard let onPasteAttachments, ComposerPaste.hasAttachments(pasteboard) else {
            super.paste(sender)
            return
        }
        let pasted = ComposerPaste.pasted(from: pasteboard)
        guard !pasted.isEmpty else {
            super.paste(sender)
            return
        }
        Task { @MainActor in
            let attachments = await Task.detached(priority: .userInitiated) {
                ComposerPaste.attachments(from: pasted)
            }.value
            if !attachments.isEmpty {
                onPasteAttachments(attachments)
            }
        }
    }
}

/// a file dropped on the field goes where one dropped on the chat goes, never in as its path;
/// words dropped stay the field's
extension ComposerTextView: UITextDropDelegate {
    func textDroppableView(_: UIView & UITextDroppable, proposalForDrop drop: UITextDropRequest) -> UITextDropProposal {
        let hasFiles = drop.dropSession.items.contains { ChatDrop.plan(for: $0.itemProvider) != .skip }
        guard hasFiles else { return drop.suggestedProposal }
        guard onDropFiles != nil, isEditable else { return UITextDropProposal(operation: .forbidden) }
        let proposal = UITextDropProposal(operation: .copy)
        proposal.dropPerformer = .delegate
        return proposal
    }

    func textDroppableView(_: UIView & UITextDroppable, willPerformDrop drop: UITextDropRequest) {
        guard let onDropFiles else { return }
        let providers = drop.dropSession.items.map(\.itemProvider)
        guard providers.contains(where: { ChatDrop.plan(for: $0) != .skip }) else { return }
        onDropFiles(providers)
    }
}
