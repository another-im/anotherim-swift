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
                    .fixedSize()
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
                    .fixedSize(horizontal: false, vertical: true)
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
    func kitPageChromeStrip<Strip: View>(
        _ title: String,
        subtitle: String? = nil,
        @ViewBuilder strip: @escaping () -> Strip
    ) -> some View {
        modifier(KitPageChrome(title: title, subtitle: subtitle, peer: nil, trailing: { EmptyView() }, strip: strip))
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
                .truncationMode(.tail)
        }
        .foregroundStyle(tint)
        .padding(.horizontal, SharedStyle.Space.x4)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.vertical, SharedStyle.Space.x8)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: SharedStyle.Radius.x12, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: SharedStyle.Radius.x12, style: .continuous))
    }
}

/// The round actions in a row, alike in width while each word fits so, a long word's wider when it does not; in pairs
/// where the row is too narrow for whole words.
struct KitActionTiles: Layout {
    private static let spacing = SharedStyle.Space.x8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache _: inout ()) -> CGSize {
        let width = proposal.width ?? Self.length(needs(Array(subviews)))
        return CGSize(width: width, height: Self.length(rows(subviews, width: width).map(\.height)))
    }

    func placeSubviews(in bounds: CGRect, proposal _: ProposedViewSize, subviews: Subviews, cache _: inout ()) {
        var y = bounds.minY
        for row in rows(subviews, width: bounds.width) {
            var x = bounds.minX
            for (tile, width) in zip(row.tiles, row.widths) {
                tile.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(width: width, height: row.height))
                x += width + Self.spacing
            }
            y += row.height + Self.spacing
        }
    }

    private struct Row {
        let tiles: [LayoutSubview]
        let widths: [CGFloat]
        let height: CGFloat
    }

    private func needs(_ tiles: [LayoutSubview]) -> [CGFloat] {
        tiles.map { max(SharedStyle.Size.hitTarget, $0.sizeThatFits(.unspecified).width.rounded(.up)) }
    }

    private func rows(_ subviews: Subviews, width: CGFloat) -> [Row] {
        let tiles = Array(subviews)
        let perRow = Self.length(needs(tiles)) <= width ? max(tiles.count, 1) : 2
        return stride(from: 0, to: tiles.count, by: perRow).map { start in
            let row = Array(tiles[start ..< min(start + perRow, tiles.count)])
            let widths = Self.widths(needs(row), in: width - Self.spacing * CGFloat(row.count - 1))
            let heights = zip(row, widths).map { $0.sizeThatFits(ProposedViewSize(width: $1, height: nil)).height }
            return Row(tiles: row, widths: widths, height: heights.max() ?? 0)
        }
    }

    /// the room shared alike, no tile under its need while there is enough
    static func widths(_ needs: [CGFloat], in room: CGFloat) -> [CGFloat] {
        var room = room
        var rest = needs.sorted()
        while rest.count > 1, let widest = rest.last, widest > room / CGFloat(rest.count) {
            room -= widest
            rest.removeLast()
        }
        let share = room / CGFloat(max(rest.count, 1))
        return needs.map { max($0, share) }
    }

    private static func length(_ lengths: [CGFloat]) -> CGFloat {
        lengths.reduce(0, +) + spacing * CGFloat(max(lengths.count - 1, 0))
    }
}

/// A fact on a card: the caption over the value (a link opens), copied from its menu; an action at the trailing edge
/// when there is one. An address too long to stand beside its actions takes the row's whole width under them;
/// a token keeps to one line, cut in the middle.
struct KitFactRow<Trailing: View>: View {
    let caption: String
    let value: String
    var link: URL?
    var isAddress = false
    var isMonospaced = false
    let onCopy: () -> Void
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        Group {
            if isAddress {
                ViewThatFits(in: .horizontal) {
                    beside(lines: 1)
                    VStack(alignment: .leading, spacing: 0) {
                        HStack(spacing: SharedStyle.Space.x12) {
                            captionText
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            trailing()
                        }
                        valueText(lines: 2, breaksAtDots: true)
                    }
                }
            } else {
                beside(lines: isMonospaced ? 1 : nil)
            }
        }
        .kitHoldMenu {
            [.item(KitMenuItem(id: "copy", title: String(localized: .chatMessageActionsCopy), systemImage: "document.on.document", action: onCopy))]
        }
    }

    private func beside(lines: Int?) -> some View {
        HStack(spacing: SharedStyle.Space.x12) {
            VStack(alignment: .leading, spacing: SharedStyle.Space.x2) {
                captionText
                valueText(lines: lines)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            trailing()
        }
    }

    private var captionText: some View {
        Text(caption)
            .font(SharedStyle.Fonts.subheadline)
            .foregroundStyle(SharedStyle.Colors.Text.sub)
    }

    /// an address broken at its own marks, not with a hyphen that is not in it
    private func valueText(lines: Int?, breaksAtDots: Bool = false) -> some View {
        Group {
            if let link {
                Link(value, destination: link)
                    .foregroundStyle(SharedStyle.Colors.Elements.active)
            } else {
                Text(breaksAtDots ? value.replacing(/[@.]/) { "\($0.output)\u{200B}" } : value)
                    .foregroundStyle(SharedStyle.Colors.Text.main)
                    .accessibilityLabel(value)
            }
        }
        .font(isMonospaced ? SharedStyle.Fonts.subheadline.monospaced() : SharedStyle.Fonts.body)
        .lineLimit(lines)
        .truncationMode(.middle)
        .help(isAddress ? value : "")
    }
}

extension KitFactRow where Trailing == EmptyView {
    init(caption: String, value: String, link: URL? = nil, onCopy: @escaping () -> Void) {
        self.init(caption: caption, value: value, link: link, onCopy: onCopy, trailing: { EmptyView() })
    }
}
