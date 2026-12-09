import SwiftfulRouting
import SwiftUI

/// A section's title in the guide's name, for a `Section` whose header is built by hand (style guide 1а).
struct KitSectionTitle: View {
    let text: String

    var body: some View {
        Text(text)
            .font(SharedStyle.Fonts.sectionTitle)
            .textCase(.uppercase)
            .foregroundStyle(SharedStyle.Colors.Text.sub)
    }
}

/// A section's note in the guide's name; red when it says what is wrong.
struct KitSectionNote: View {
    let text: String
    var isProblem = false

    var body: some View {
        Text(text)
            .font(SharedStyle.Fonts.sectionNote)
            .foregroundStyle(isProblem ? SharedStyle.Colors.Status.red : SharedStyle.Colors.Text.sub)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// A row of a value read: its name at the leading edge, the value after it, wrapping, selectable (a server, a
/// fingerprint, a device's number). On a large text the value goes under the name.
struct KitValueRow: View {
    let title: String
    let value: String
    var isMonospaced = false

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: SharedStyle.Space.x12) {
                name
                Spacer(minLength: SharedStyle.Space.x8)
                valueText
                    .multilineTextAlignment(.trailing)
            }
            VStack(alignment: .leading, spacing: SharedStyle.Space.x2) {
                name
                valueText
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var name: some View {
        Text(title)
            .font(SharedStyle.Fonts.body)
            .foregroundStyle(SharedStyle.Colors.Text.main)
    }

    private var valueText: some View {
        Text(value)
            .font(isMonospaced ? SharedStyle.Fonts.subheadline.monospaced() : SharedStyle.Fonts.body)
            .foregroundStyle(SharedStyle.Colors.Text.sub)
            .textSelection(.enabled)
    }
}

/// A row that does something rather than opening a page: the accent's words, red for a destructive one, a
/// spinner at the trailing edge while it works.
struct KitActionRow: View {
    let title: String
    var systemImage: String?
    var role: ButtonRole?
    var isWorking = false
    let action: () -> Void

    var body: some View {
        Button(role: role, action: action) {
            HStack(spacing: SharedStyle.Space.x12) {
                if let systemImage {
                    KitIconTile(systemImage: systemImage, tint: role == .destructive ? Color(.systemRed) : Color(.systemBlue))
                }
                Text(title)
                    .font(SharedStyle.Fonts.body)
                    .foregroundStyle(role == .destructive ? SharedStyle.Colors.Status.red : SharedStyle.Colors.Elements.active)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if isWorking {
                    ProgressView()
                }
            }
            .frame(minHeight: SharedStyle.Size.hitTarget - SharedStyle.Space.x8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isWorking)
    }
}

/// A screen's head in a form: a large picture or glyph, a title and lines under it, centred, no card behind it
/// (the lock, the welcome's account card, a profile's top).
struct KitFormHead<Picture: View>: View {
    let title: String
    var subtitle: String?
    @ViewBuilder var picture: () -> Picture

    var body: some View {
        VStack(spacing: SharedStyle.Space.x8) {
            picture()
                .padding(.bottom, SharedStyle.Space.x4)
            Text(title)
                .font(SharedStyle.Fonts.title2.weight(.semibold))
                .foregroundStyle(SharedStyle.Colors.Text.main)
                .multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)
            if let subtitle, !subtitle.isEmpty {
                Text(subtitle)
                    .font(SharedStyle.Fonts.subheadline)
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
                    .multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity)
        .fixedSize(horizontal: false, vertical: true)
        .listRowBackground(Color.clear)
        .listRowInsets(EdgeInsets(top: SharedStyle.Space.x8, leading: SharedStyle.Space.x16, bottom: SharedStyle.Space.x8, trailing: SharedStyle.Space.x16))
    }
}

extension View {
    /// A form sheet's system bar with only a leading word (Cancel, Later) that answers it: the question's own
    /// buttons are in the form.
    func kitSheetFormBar(_ title: String, cancelTitle: String, isEnabled: Bool = true, onCancel: @escaping () -> Void) -> some View {
        navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(cancelTitle, action: onCancel)
                        .disabled(!isEnabled)
                }
            }
            .tint(SharedStyle.Colors.Elements.active)
    }
}

/// Back on a pushed page; none at the root of a modal, of the info panel or of the settings pane, where there is
/// nothing under the page. Esc in a modal.
struct KitPageBack: View {
    @Environment(\.router) private var router
    @Environment(\.sharedModal) private var modal
    @Environment(\.isInfoPanelRoot) private var isInfoPanelRoot
    @Environment(\.isModalRoot) private var isModalRoot
    @Environment(\.isSettingsPaneRoot) private var isSettingsPaneRoot
    var isHidden = false

    var body: some View {
        if !isInfoPanelRoot, !isModalRoot, !isSettingsPaneRoot, !isHidden {
            KitBackButton { router.dismissScreen() }
                .keyboardShortcut(modal != nil ? .cancelAction : nil)
        }
    }
}

/// The system's share sheet for files or words.
struct KitActivitySheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context _: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_: UIActivityViewController, context _: Context) {}
}
