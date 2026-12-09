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

/// Who a page is about, for its bar once the page's own head has scrolled away under it.
struct KitPagePeer {
    let name: String
    let line: ChatHeaderLine
    let avatar: AnyView

    /// how far the page scrolls before the bar takes the peer: the large picture and the name under it
    static let revealOffset: CGFloat = SharedListRowIconSize.large.size + SharedStyle.Space.x48
}

extension View {
    /// A page's own bar wherever the page stands: pushed, Back; at a modal's root the cross that closes it at the
    /// leading edge (Esc); at the root of the wide window's info panel the cross that shuts the panel at the trailing
    /// edge. With `peer`, the title gives way to who the page is about once its head has scrolled away.
    func kitPageChrome<Trailing: View>(
        _ title: String,
        subtitle: String? = nil,
        peer: KitPagePeer? = nil,
        @ViewBuilder trailing: @escaping () -> Trailing = { EmptyView() }
    ) -> some View {
        modifier(KitPageChrome(title: title, subtitle: subtitle, peer: peer, trailing: trailing, strip: { EmptyView() }))
    }

    /// The same bar with a strip under it: a page's search field, its tabs.
    func kitPageChrome<Trailing: View, Strip: View>(
        _ title: String,
        subtitle: String? = nil,
        @ViewBuilder trailing: @escaping () -> Trailing = { EmptyView() },
        @ViewBuilder strip: @escaping () -> Strip
    ) -> some View {
        modifier(KitPageChrome(title: title, subtitle: subtitle, peer: nil, trailing: trailing, strip: strip))
    }
}

private struct KitPageChrome<Trailing: View, Strip: View>: ViewModifier {
    @Environment(\.router) private var router
    @Environment(\.sharedModal) private var modal
    @Environment(\.isModalRoot) private var isModalRoot
    @Environment(\.isInfoPanelRoot) private var isInfoPanelRoot
    @Environment(\.chatPane) private var chatPane
    let title: String
    let subtitle: String?
    let peer: KitPagePeer?
    let trailing: () -> Trailing
    let strip: () -> Strip
    @State private var showsPeer = false

    func body(content: Content) -> some View {
        content
            .onScrollGeometryChange(for: Bool.self) { geometry in
                geometry.contentOffset.y + geometry.contentInsets.top > KitPagePeer.revealOffset
            } action: { _, scrolledPast in
                guard peer != nil, scrolledPast != showsPeer else { return }
                withAnimation(SharedStyle.Motion.fade) { showsPeer = scrolledPast }
            }
            .kitBar(
                leading: {
                    KitPageBack()
                    if let modal, isModalRoot {
                        KitCloseButton { modal.close(from: router) }
                            .keyboardShortcut(.cancelAction)
                    }
                },
                title: {
                    ZStack {
                        if showsPeer, let peer {
                            ChatHeaderIdentityLabel(name: peer.name, line: peer.line, centred: true) { peer.avatar }
                                .transition(.opacity)
                        } else {
                            KitBarTitle(title: title, subtitle: subtitle)
                                .transition(.opacity)
                        }
                    }
                },
                trailing: {
                    trailing()
                    if modal == nil, isInfoPanelRoot {
                        KitCloseButton { chatPane?.closeInfo() }
                    }
                },
                strip: strip
            )
    }
}

/// The face of a round action under a page's picture, for a `Menu`'s label beside `KitActionButton`s.
struct KitActionFace: View {
    let systemImage: String
    let title: String
    var tint: Color = SharedStyle.Colors.Elements.active

    var body: some View {
        VStack(spacing: SharedStyle.Space.x4) {
            Image(systemName: systemImage)
                .font(SharedStyle.Fonts.glyph)
                .frame(minHeight: SharedStyle.Size.hitTarget - SharedStyle.Space.x12)
            Text(title)
                .font(SharedStyle.Fonts.caption)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .foregroundStyle(tint)
        .frame(maxWidth: .infinity)
        .padding(.vertical, SharedStyle.Space.x8)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: SharedStyle.Radius.medium, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: SharedStyle.Radius.medium, style: .continuous))
    }
}

/// A fact on a card: the caption over the value (a link opens), copied from its menu; an address keeps to one line,
/// cut in the middle; an action at the trailing edge when there is one.
struct KitFactRow<Trailing: View>: View {
    let caption: String
    let value: String
    var link: URL?
    var isAddress = false
    let onCopy: () -> Void
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(spacing: SharedStyle.Space.x12) {
            VStack(alignment: .leading, spacing: SharedStyle.Space.x2) {
                Text(caption)
                    .font(SharedStyle.Fonts.subheadline)
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
                Group {
                    if let link {
                        Link(value, destination: link)
                            .foregroundStyle(SharedStyle.Colors.Elements.active)
                    } else {
                        Text(value)
                            .foregroundStyle(SharedStyle.Colors.Text.main)
                    }
                }
                .font(SharedStyle.Fonts.body)
                .lineLimit(isAddress ? 1 : nil)
                .truncationMode(.middle)
                .help(isAddress ? value : "")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            trailing()
        }
        .contextMenu {
            Button(String(localized: .chatMessageActionsCopy), systemImage: "document.on.document", action: onCopy)
        }
    }
}

extension KitFactRow where Trailing == EmptyView {
    init(caption: String, value: String, link: URL? = nil, onCopy: @escaping () -> Void) {
        self.init(caption: caption, value: value, link: link, onCopy: onCopy, trailing: { EmptyView() })
    }
}
