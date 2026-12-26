import SwiftUI

/// who is verified: another device of the account, a contact or a room's member by their keys, the other end of a
/// secret chat
enum VerifySubject {
    case ownDevice(OwnVerify, opened: OwnVerifySession)
    case contact(VerifyCodeReader, name: String)
    case secretChat(SecretSession, name: String)
}

/// the one verification sheet: who and why, the ways to compare, and how it ended, on the same frame. each case brings
/// its own ways and answers
struct VerifySheet: View {
    let subject: VerifySubject

    var body: some View {
        switch subject {
        case let .ownDevice(verify, opened): VerifyOwnDevice(verify: verify, opened: opened)
        case let .contact(reader, name): VerifyContact(reader: reader, name: name)
        case let .secretChat(secret, name): VerifySecretChat(secret: secret, name: name)
        }
    }
}

/// who is verified, over the ways
struct VerifyHead {
    let name: String
    /// what tells them from a namesake: a device's number, an address
    let detail: String
    var why: String?
}

struct VerifyWay<Way: Hashable>: Identifiable {
    let id: Way
    let title: String
}

/// how a comparison ended
struct VerifyOutcome: Equatable {
    enum Kind {
        case verified, failed, cancelled
    }

    let kind: Kind
    let title: String
    var note: String?
}

struct VerifyAction: Identifiable {
    let title: String
    var systemImage: String?
    var kind: KitButtonStyle.Kind = .primary
    var isEnabled = true
    let run: () -> Void

    var id: String { title }
}

/// what an answer asks of libtacky, one at a time, and why it was refused
@MainActor
final class VerifyWork: ObservableObject {
    @Published private(set) var isBusy = false
    @Published var error: String?

    func run(error words: @escaping (any Error) -> String, _ work: @escaping @MainActor () async throws -> Void) {
        guard !isBusy else { return }
        isBusy = true
        error = nil
        Task {
            defer { isBusy = false }
            do {
                try await work()
            } catch {
                self.error = words(error)
            }
        }
    }
}

extension EnvironmentValues {
    /// the field typed in, for the frame to keep it in sight
    @Entry var verifyTyped: Binding<String?> = .constant(nil)
}

extension View {
    /// a text field of the sheet, in the row with this id
    func verifyField(_ id: String) -> some View {
        modifier(VerifyField(id: id))
    }
}

private struct VerifyField: ViewModifier {
    @Environment(\.verifyTyped) private var typed
    @FocusState private var isFocused: Bool
    let id: String

    func body(content: Content) -> some View {
        content
            .focused($isFocused)
            .onChange(of: isFocused) { _, isFocused in
                if isFocused { typed.wrappedValue = id } else { leave() }
            }
            .onDisappear(perform: leave)
    }

    private func leave() {
        if typed.wrappedValue == id { typed.wrappedValue = nil }
    }
}

/// the frame every case is drawn on: the head, the ways when there are several, the way's own rows or the outcome in
/// their place, an error, and the answers. they are held at the foot where the window has room, but never on a comparison
/// (`isCompared`): "they match" comes after what is compared, or it is in reach before that is seen. nor while a field
/// is typed in: over the keyboard they would cover it
struct VerifyFrame<Way: Hashable, Content: View>: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.verticalSizeClass) private var heightClass
    @State private var typed: String?
    let head: VerifyHead
    var ways: [VerifyWay<Way>] = []
    @Binding var way: Way
    var outcome: VerifyOutcome?
    /// the ways stay over an outcome: another one may still tell more
    var keepsWays = false
    var error: String?
    var isWorking = false
    var isCompared = false
    let actions: [VerifyAction]
    var closeTitle = String(localized: "OwnVerify.close", defaultValue: "Close")
    let onClose: () -> Void
    @ViewBuilder var content: () -> Content

    private var holdsAnswers: Bool {
        !typeSize.isAccessibilitySize && heightClass != .compact && (!isCompared || outcome != nil) && typed == nil
    }

    var body: some View {
        ScrollViewReader { proxy in
            form
                .onChange(of: typed) { _, typed in show(typed, proxy) }
                .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardDidShowNotification)) { _ in show(typed, proxy) }
        }
        .environment(\.verifyTyped, $typed)
    }

    private func show(_ field: String?, _ proxy: ScrollViewProxy) {
        guard let field else { return }
        withAnimation { proxy.scrollTo(field, anchor: .center) }
    }

    private var form: some View {
        KitForm {
            headSection
            if ways.count > 1, outcome == nil || keepsWays { waysSection }
            if let outcome {
                Section { VerifyOutcomeRow(outcome: outcome) }
            } else {
                content()
            }
            if let error {
                Section { KitFormError(text: error) }
            }
            if !holdsAnswers, !actions.isEmpty {
                // a footer: a row would cut the buttons to the card's corners
                Section {} footer: {
                    answers.listRowInsets(EdgeInsets())
                }
            }
        }
        .listSectionSpacing(.compact)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if holdsAnswers, !actions.isEmpty {
                answers
                    .padding(.horizontal, SharedStyle.Space.x16)
                    .padding(.vertical, SharedStyle.Space.x12)
                    .background(.bar)
                    .overlay(alignment: .top) { KitBarRule() }
            }
        }
        .kitSheetFormBar(String(localized: "OwnVerify.verify", defaultValue: "Verify"), cancelTitle: closeTitle, onCancel: onClose)
    }

    private var headSection: some View {
        Section {
            VStack(spacing: SharedStyle.Space.x4) {
                Text(head.name)
                    .font(SharedStyle.Fonts.title2.weight(.bold))
                    .foregroundStyle(SharedStyle.Colors.Text.main)
                    .accessibilityAddTraits(.isHeader)
                Text(head.detail)
                    .font(SharedStyle.Fonts.footnote)
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
                if let why = head.why, outcome == nil {
                    Text(why)
                        .font(SharedStyle.Fonts.subheadline)
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                }
            }
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity)
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets())
        }
    }

    /// segments; a row each where the text is too large for them
    @ViewBuilder private var waysSection: some View {
        let picker = Picker(String(localized: "OwnVerify.way", defaultValue: "How to compare"), selection: $way) {
            ForEach(ways) { way in
                Text(way.title).tag(way.id)
            }
        }
        .labelsHidden()
        Section {
            if typeSize.isAccessibilitySize {
                picker
                    .pickerStyle(.inline)
                    .font(SharedStyle.Fonts.body)
            } else {
                picker
                    .pickerStyle(.segmented)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
            }
        }
    }

    private var answers: some View {
        VStack(spacing: SharedStyle.Space.x8) {
            ForEach(actions) { action in
                Button(action: action.run) {
                    HStack(spacing: SharedStyle.Space.x8) {
                        if let systemImage = action.systemImage {
                            Image(systemName: systemImage).accessibilityHidden(true)
                        }
                        Text(action.title)
                    }
                }
                .buttonStyle(KitButtonStyle(kind: action.kind))
                .disabled(isWorking || !action.isEnabled)
            }
        }
    }
}

/// a shield, a line, and what is left to do
private struct VerifyOutcomeRow: View {
    let outcome: VerifyOutcome

    var body: some View {
        VStack(spacing: SharedStyle.Space.x8) {
            Image(systemName: outcome.kind == .verified ? "checkmark.shield.fill" : "xmark.shield.fill")
                .font(SharedStyle.Fonts.largeTitle)
                .foregroundStyle(tint)
                .accessibilityHidden(true)
            Text(outcome.title)
                .font(SharedStyle.Fonts.body.weight(.semibold))
                .foregroundStyle(SharedStyle.Colors.Text.main)
            if let note = outcome.note {
                Text(note)
                    .font(SharedStyle.Fonts.subheadline)
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
            }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(.vertical, SharedStyle.Space.x12)
        .accessibilityElement(children: .combine)
    }

    private var tint: Color {
        switch outcome.kind {
        case .verified: SharedStyle.Colors.Status.green
        case .failed: SharedStyle.Colors.Status.red
        case .cancelled: SharedStyle.Colors.Text.sub
        }
    }
}

/// a wait for the other side
struct VerifyWaitingRow: View {
    let text: String

    var body: some View {
        HStack(spacing: SharedStyle.Space.x12) {
            ProgressView()
            Text(text)
                .font(SharedStyle.Fonts.body)
                .foregroundStyle(SharedStyle.Colors.Text.sub)
        }
        .accessibilityElement(children: .combine)
    }
}

/// a key as a code, on white in the dark too: a camera reads it no other way
struct VerifyCodeImage: View {
    let image: UIImage
    let label: String

    private static let made: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 1
        return cache
    }()

    /// nil when there is nothing to draw or it does not fit a code; kept, as every redraw asks
    static func image(_ uri: String) -> UIImage? {
        guard !uri.isEmpty else { return nil }
        if let image = made.object(forKey: uri as NSString) { return image }
        guard let image = QRCodeImage.make(uri) else { return nil }
        made.setObject(image, forKey: uri as NSString)
        return image
    }

    var body: some View {
        Image(uiImage: image)
            .interpolation(.none)
            .resizable()
            .scaledToFit()
            .frame(maxWidth: 240)
            .padding(SharedStyle.Space.x8)
            .background(Color.white)
            .frame(maxWidth: .infinity)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(label)
            .accessibilityAddTraits(.isImage)
    }
}

/// the other side's code as text, where there is no camera
struct VerifyPasteRow: View {
    @Binding var text: String
    let isWorking: Bool
    var usesOnReturn = false
    let onUse: () -> Void

    private var isEmpty: Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        HStack(spacing: SharedStyle.Space.x8) {
            TextField(String(localized: "OwnVerify.paste", defaultValue: "Paste the code"), text: $text)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .font(SharedStyle.Fonts.body)
                .verifyField("code")
                .onSubmit { if usesOnReturn, !isWorking, !isEmpty { onUse() } }
            Button(String(localized: "OwnVerify.paste.use", defaultValue: "Use"), action: onUse)
                .buttonStyle(.borderless)
                .foregroundStyle(SharedStyle.Colors.Elements.active.opacity(isWorking || isEmpty ? SharedStyle.Dim.muted : 1))
                .disabled(isWorking || isEmpty)
        }
        .id("code")
    }
}
