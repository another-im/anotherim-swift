import SwiftUI

/// One line of the own menu: words, a glyph after them, a tick, red for a destructive act, or a submenu.
struct KitMenuItem: Identifiable {
    enum Role {
        case normal
        case destructive
    }

    let id: String
    var title: String
    var subtitle: String?
    var systemImage: String?
    var role: Role = .normal
    var isChecked = false
    var isEnabled = true
    /// a count after the words, as a tab's; none at zero
    var unread = 0
    /// a submenu, opened in the panel's place with a way back
    var children: [KitMenuEntry] = []
    var action: (() -> Void)?

    var unreadWords: String {
        unread > 0 ? String(localized: "ChatsList.folder.unreadCount", defaultValue: "\(unread) unread") : ""
    }
}

enum KitMenuEntry: Identifiable {
    case item(KitMenuItem)
    case separator(String)
    /// words the menu only shows (`KitMenuNote`), the system menu's section heading
    case note(String, String)
    /// a line of the caller's own: who saw a message
    case custom(String, AnyView)
    /// a piece of the caller's own apart from the panel (`KitMenuBar`): a message's reactions
    case bar(String, AnyView)

    var id: String {
        switch self {
        case .item(let item): item.id
        case .separator(let id): "separator." + id
        case .note(let id, _): "note." + id
        case .custom(let id, _): "custom." + id
        case .bar(let id, _): "bar." + id
        }
    }
}

/// The own menu's panel, drawn as the system's context menu of iOS 27: 250 wide, rounded 32, rows of 42 with
/// the glyph after the words, glass on iOS 26 (style guide 4в8). A submenu takes the panel's place.
struct KitMenuPanel: View {
    let entries: [KitMenuEntry]
    var maxHeight: CGFloat = .infinity
    var maxWidth: CGFloat = .infinity
    /// the custom line that takes the whole panel from the start, for pictures of it
    var opened: String?
    /// the panel's whole size, before `maxHeight` cuts it, for placing it
    var onNaturalSize: (CGSize) -> Void = { _ in }
    /// a custom line took the whole panel (`KitMenuExpand`), or gave it back
    var onExpand: (Bool) -> Void = { _ in }
    /// a line acted: the menu goes where it stands, nothing sent back (`KitLiftOverlay.leave`); else as `onDismiss`
    var onAct: (() -> Void)?
    /// closed without an act: Esc, a tap on the ground
    let onDismiss: () -> Void

    @State private var path: [KitMenuItem] = []
    /// the custom line that took the whole panel, the list of who saw a message; the other lines make way for it
    @State private var expanded: String?
    @State private var contentHeight: CGFloat = 0
    @ScaledMetric(relativeTo: .body) private var width = SharedStyle.Size.menuWidth
    /// the keyboard's, where the menu is shown by `KitMenuCover`
    @Environment(KitMenuKeys.self) private var keys: KitMenuKeys?

    var body: some View {
        let shown = expanded.map { id in entries.filter { $0.id == id } } ?? path.last?.children ?? entries
        let hasTick = shown.contains { if case .item(let item) = $0 { item.isChecked } else { false } }
        ScrollView {
            VStack(spacing: 0) {
                if let parent = path.last, expanded == nil {
                    backRow(parent)
                    separator
                }
                ForEach(shown) { entry in
                    switch entry {
                    case .item(let item): row(item, hasTick: hasTick)
                    case .separator: separator
                    case .note(_, let text): KitMenuNote(text: text)
                    case .custom(_, let view): view.environment(\.kitMenuExpand, expander(entry.id))
                    case .bar: EmptyView()
                    }
                }
            }
            .padding(.vertical, SharedStyle.Space.x8)
            .environment(\.kitMenuDismiss, KitMenuDismiss(onAct ?? onDismiss))
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                contentHeight = height
                onNaturalSize(CGSize(width: panelWidth, height: height))
            }
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(width: panelWidth, height: min(contentHeight, maxHeight))
        .kitGlass(in: RoundedRectangle(cornerRadius: SharedStyle.Radius.menu, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: SharedStyle.Radius.menu, style: .continuous))
        .animation(SharedStyle.Motion.menu, value: path.count)
        .animation(SharedStyle.Motion.menu, value: expanded)
        .onAppear {
            keys?.onKey = { press($0) }
            if let opened, expanded == nil { expand(opened) }
        }
    }

    private func expander(_ id: String) -> KitMenuExpand {
        KitMenuExpand(isExpanded: expanded == id) { expand(id) }
    }

    /// the line `id` takes the whole panel, or gives it back; the keys are the field's while it has it
    private func expand(_ id: String) {
        expanded = expanded == id ? nil : id
        keys?.lit = nil
        keys?.takesTyping = expanded != nil
        onExpand(expanded != nil)
    }

    private func act(_ item: KitMenuItem) {
        if !item.children.isEmpty {
            path.append(item)
            keys?.lit = nil
        } else {
            (onAct ?? onDismiss)()
            item.action?()
        }
    }

    /// an arrow lights the next line that acts, round from the end; right opens the lit submenu, left goes back
    private func press(_ key: KitMenuKeys.Key) {
        guard let keys, expanded == nil else { return }
        let shown = path.last?.children ?? entries
        let lines = Self.lines(shown)
        let lit = lines.first { $0.id == keys.lit }
        switch key {
        case .up, .down:
            keys.lit = Self.step(lines.map(\.id), from: keys.lit, down: key == .down)

        case .right:
            if let lit, !lit.children.isEmpty {
                act(lit)
                keys.lit = Self.lines(lit.children).first?.id
            }

        case .left:
            if let parent = path.popLast() {
                keys.lit = parent.id
            }

        case .enter:
            if let lit {
                let opens = !lit.children.isEmpty
                act(lit)
                if opens { keys.lit = Self.lines(lit.children).first?.id }
            }
        }
    }

    /// the lines that act, in order
    static func lines(_ entries: [KitMenuEntry]) -> [KitMenuItem] {
        entries.compactMap { entry in
            guard case .item(let item) = entry, item.isEnabled else { return nil }
            return item
        }
    }

    /// the line after (or before) `current`, round from the end; the first (or the last) when none is lit
    static func step(_ ids: [String], from current: String?, down: Bool) -> String? {
        guard !ids.isEmpty else { return nil }
        guard let current, let index = ids.firstIndex(of: current) else { return down ? ids.first : ids.last }
        return ids[(index + (down ? 1 : -1) + ids.count) % ids.count]
    }

    private var panelWidth: CGFloat {
        min(width, SharedStyle.Size.menuWidth * 1.6, maxWidth)
    }

    private var separator: some View {
        KitMenuSeparator()
    }

    /// a tick on one line makes room for it on all
    private func row(_ item: KitMenuItem, hasTick: Bool) -> some View {
        Button {
            act(item)
        } label: {
            HStack(spacing: SharedStyle.Space.x12) {
                if hasTick {
                    Image(systemName: "checkmark")
                        .font(SharedStyle.Fonts.body.weight(.semibold))
                        .opacity(item.isChecked ? 1 : 0)
                }
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: SharedStyle.Space.x8) {
                        Text(item.title)
                            .font(SharedStyle.Fonts.body)
                        if item.unread > 0 {
                            KitCountBadge(count: UInt64(item.unread))
                                .fixedSize()
                        }
                    }
                    if let subtitle = item.subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(SharedStyle.Fonts.footnote)
                            .foregroundStyle(SharedStyle.Colors.Text.sub)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if !item.children.isEmpty {
                    Image(systemName: "chevron.right")
                        .font(SharedStyle.Fonts.footnote.weight(.semibold))
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                } else if let image = item.systemImage {
                    Image(systemName: image)
                        .font(SharedStyle.Fonts.body)
                        .frame(minWidth: SharedStyle.Space.x24)
                }
            }
            .foregroundStyle(item.role == .destructive ? SharedStyle.Colors.Status.red : SharedStyle.Colors.Text.main)
            .padding(.horizontal, SharedStyle.Space.x20)
            .padding(.vertical, SharedStyle.Space.x4)
            .frame(minHeight: SharedStyle.Size.menuRow)
            .contentShape(Rectangle())
        }
        .buttonStyle(KitMenuRowStyle(isLit: keys?.lit == item.id))
        .onHover { inside in
            guard let keys, item.isEnabled else { return }
            if inside {
                keys.lit = item.id
            } else if keys.lit == item.id {
                keys.lit = nil
            }
        }
        .disabled(!item.isEnabled)
        .opacity(item.isEnabled ? 1 : SharedStyle.Dim.muted)
        .accessibilityLabel(item.title)
        .accessibilityValue(item.unreadWords)
        .accessibilityAddTraits(item.isChecked ? .isSelected : [])
        .accessibilityIdentifier("kit.menu." + item.id)
    }

    private func backRow(_ parent: KitMenuItem) -> some View {
        Button {
            path.removeLast()
        } label: {
            HStack(spacing: SharedStyle.Space.x8) {
                Image(systemName: "chevron.left")
                    .font(SharedStyle.Fonts.footnote.weight(.semibold))
                Text(parent.title)
                    .font(SharedStyle.Fonts.body.weight(.semibold))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .foregroundStyle(SharedStyle.Colors.Text.main)
            .padding(.horizontal, SharedStyle.Space.x20)
            .padding(.vertical, SharedStyle.Space.x4)
            .frame(minHeight: SharedStyle.Size.menuRow)
            .contentShape(Rectangle())
        }
        .buttonStyle(KitMenuRowStyle())
        .accessibilityLabel(String(localized: "Kit.back", defaultValue: "Back"))
    }
}

/// The menu's piece apart from its panel, a glass capsule (style guide 4в8): a message's reactions, over the message.
/// Opened (`KitMenuExpand`), it grows into a panel of its own and the menu's lines make way.
struct KitMenuBar<Line: View>: View {
    let isExpanded: Bool
    let onExpand: () -> Void
    let onAct: () -> Void
    let onSize: (CGSize) -> Void
    @ViewBuilder let line: () -> Line

    var body: some View {
        // half the bar's height at most, so a capsule until it opens
        let shape = RoundedRectangle(cornerRadius: SharedStyle.Radius.menu, style: .continuous)
        line()
            .environment(\.kitMenuExpand, KitMenuExpand(isExpanded: isExpanded, onExpand))
            .environment(\.kitMenuDismiss, KitMenuDismiss(onAct))
            .onGeometryChange(for: CGSize.self) { $0.size } action: { onSize($0) }
            .kitGlass(in: shape)
            .clipShape(shape)
            .accessibilityElement(children: .contain)
    }
}

/// The gap between the menu's groups.
struct KitMenuSeparator: View {
    var body: some View {
        Rectangle()
            .fill(SharedStyle.Colors.Shape.separator)
            .frame(height: SharedStyle.Space.x6)
            .opacity(0.5)
            .accessibilityHidden(true)
    }
}

/// A menu's line pressed, or lit by the arrows or the pointer.
struct KitMenuRowStyle: ButtonStyle {
    /// lit by the arrows or the pointer
    var isLit = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(configuration.isPressed || isLit ? Color(.systemFill) : .clear)
    }
}

/// A line of words the menu only shows: why a send failed, a room's state.
struct KitMenuNote: View {
    let text: String

    var body: some View {
        Text(text)
            .font(SharedStyle.Fonts.footnote)
            .foregroundStyle(SharedStyle.Colors.Text.sub)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, SharedStyle.Space.x20)
            .padding(.vertical, SharedStyle.Space.x8)
    }
}

/// What closes the menu a line is in: the reactions call it before their own act.
struct KitMenuDismiss {
    private let action: () -> Void

    init(_ action: @escaping () -> Void = {}) {
        self.action = action
    }

    func callAsFunction() {
        action()
    }
}

/// What opens a custom line over the whole panel, or the bar into one, the other lines making way, and gives it back:
/// the reactions' triangle opening their full list, as Telegram's does.
struct KitMenuExpand {
    var isExpanded = false
    private let action: () -> Void

    init(isExpanded: Bool = false, _ action: @escaping () -> Void = {}) {
        self.isExpanded = isExpanded
        self.action = action
    }

    func callAsFunction() {
        action()
    }
}

/// What runs a custom line's act once the menu's cover is gone (`KitMenuEntry.deferred`), so it can present a page
/// of its own; where nothing defers it, at once.
struct KitMenuLater {
    private let keep: (@escaping () -> Void) -> Void

    init(_ keep: @escaping (@escaping () -> Void) -> Void = { $0() }) {
        self.keep = keep
    }

    func callAsFunction(_ act: @escaping () -> Void) {
        keep(act)
    }
}

extension EnvironmentValues {
    @Entry var kitMenuDismiss = KitMenuDismiss()
    @Entry var kitMenuLater = KitMenuLater()
    @Entry var kitMenuExpand = KitMenuExpand()
}

/// The same lines as the system's menu, for a right click on the mac and wherever the system draws the menu:
/// a submenu a `Menu`, a separator a `Divider`, a note a section's heading; a custom line or a bar has no system form and
/// is left out.
struct KitSystemMenu: View {
    let entries: [KitMenuEntry]

    var body: some View {
        ForEach(entries) { entry in
            switch entry {
            case .item(let item): Self.item(item)
            case .separator: Divider()
            case .note(_, let text): Section(text) {}
            case .custom, .bar: EmptyView()
            }
        }
    }

    private static func item(_ item: KitMenuItem) -> AnyView {
        if !item.children.isEmpty {
            return AnyView(Menu {
                KitSystemMenu(entries: item.children)
            } label: {
                label(item)
            })
        }
        return AnyView(Button(role: item.role == .destructive ? .destructive : nil) {
            item.action?()
        } label: {
            label(item)
        }
        .disabled(!item.isEnabled))
    }

    /// a second line of words is the system menu's subtitle, and so is a count: the menu draws no badge
    @ViewBuilder
    private static func label(_ item: KitMenuItem) -> some View {
        let words = VStack {
            Text(item.title)
            if let subtitle = item.subtitle, !subtitle.isEmpty {
                Text(subtitle)
            }
            if item.unread > 0 {
                Text(item.unreadWords)
            }
        }
        if item.isChecked {
            Label { words } icon: { Image(systemName: "checkmark") }
        } else if let image = item.systemImage {
            Label { words } icon: { Image(systemName: image) }
        } else {
            words
        }
    }
}

/// Where a lifted row and its menu stand: the menu under the row while it fits, else over it, else the row
/// is moved up until the menu fits under it; a row and menu taller than the room stand from its top, the menu under
/// the whole row, and scroll together. A list's row past the room's foot (`keepsLow`) goes up only until it is inside,
/// the menu over it. A bar stands right over the row wherever the menu is, a row by the top going down for it.
enum KitMenuPlacement {
    struct Result: Equatable {
        /// how far the lifted row moves up (negative) or down to make room
        var sourceShift: CGFloat
        var panelOrigin: CGPoint
        var barOrigin: CGPoint = .zero
    }

    static func place(
        source: CGRect, panel: CGSize, bar: CGSize = .zero, in bounds: CGRect, trailing: Bool, keepsLow: Bool = false,
        gap: CGFloat = SharedStyle.Space.x8
    ) -> Result {
        func x(_ width: CGFloat) -> CGFloat {
            min(max(trailing ? source.maxX - width : source.minX, bounds.minX + gap), bounds.maxX - gap - width)
        }
        let head = bar.height > 0 ? bar.height + gap : 0
        /// the row moved by `shift`, the bar on it
        func result(_ shift: CGFloat, panelY: CGFloat) -> Result {
            Result(
                sourceShift: shift, panelOrigin: CGPoint(x: x(panel.width), y: panelY),
                barOrigin: head > 0 ? CGPoint(x: x(bar.width), y: source.minY + shift - head) : .zero
            )
        }
        let down = max(0, bounds.minY + head - source.minY)
        if source.maxY + down + gap + panel.height <= bounds.maxY {
            return result(down, panelY: source.maxY + down + gap)
        }
        let past = max(0, source.maxY - bounds.maxY)
        let over = source.minY - past - head - gap - panel.height
        if over >= bounds.minY, past == 0 || keepsLow {
            return result(-past, panelY: over)
        }
        let top = max(bounds.minY + head, bounds.maxY - panel.height - gap - source.height)
        return result(top - source.minY, panelY: top + source.height + gap)
    }

    /// how far a row and menu taller than the room are scrolled as they open over a keyboard: to the menu's foot, but its
    /// first line no higher than under the bar
    static func opening(_ place: Result, panel: CGSize, bar: CGSize = .zero, in bounds: CGRect, gap: CGFloat = SharedStyle.Space.x8) -> CGFloat {
        let head = bar.height > 0 ? bar.height + gap : 0
        return max(0, min(place.panelOrigin.y + panel.height - bounds.maxY, place.panelOrigin.y - bounds.minY - head))
    }

    /// the mac's right click: the menu's corner at the pointer, down and to the right while it fits, else up or to
    /// the left of it, as the system's menus open; the row stays where it stands, a bar heads the panel
    static func place(pointer: CGPoint, panel: CGSize, bar: CGSize = .zero, in bounds: CGRect, gap: CGFloat = SharedStyle.Space.x8) -> Result {
        let head = bar.height > 0 ? bar.height + gap : 0
        let size = CGSize(width: max(panel.width, bar.width), height: head + panel.height)
        let x = pointer.x + size.width <= bounds.maxX ? pointer.x : pointer.x - size.width
        let y = pointer.y + size.height <= bounds.maxY ? pointer.y : pointer.y - size.height
        let corner = CGPoint(
            x: min(max(x, bounds.minX), max(bounds.minX, bounds.maxX - size.width)),
            y: min(max(y, bounds.minY), max(bounds.minY, bounds.maxY - size.height))
        )
        return Result(sourceShift: 0, panelOrigin: CGPoint(x: corner.x, y: corner.y + head), barOrigin: head > 0 ? corner : .zero)
    }

    /// a panel sized anew where it stood, its line expanded: it keeps its corner and grows down, going up only as far
    /// as the room under it lacks, and the row by it does not move; one that stood over `foot`, the row's head or the
    /// pointer, stands on it still
    static func grown(from origin: CGPoint, panel: CGSize, in bounds: CGRect, foot: CGFloat = -.infinity) -> CGPoint {
        CGPoint(x: origin.x, y: max(bounds.minY, min(origin.y < foot ? foot - panel.height : origin.y, bounds.maxY - panel.height)))
    }
}

/// The overlay's panel place as last drawn, kept out of the drawing's state so keeping it redraws nothing.
final class KitMenuPlacementBox {
    private(set) var place: KitMenuPlacement.Result?

    /// `place`, kept where the panel has a size
    func kept(_ place: KitMenuPlacement.Result, sized: Bool) -> KitMenuPlacement.Result {
        self.place = sized ? place : nil
        return place
    }
}

/// A row lifted over a dimmed screen with the own menu by it (style guide 4в8): `lifted` is drawn at
/// `source`, a frame in the window, kept within the window's safe area; a tap on the ground or Esc closes it. Opened
/// by the mac's right click, the menu stands at the pointer and nothing is lifted (owner, 2026-12-14). A `.bar` among
/// the entries stands apart from the panel, over the row.
struct KitLiftOverlay<Lifted: View>: View {
    let source: CGRect
    var trailing = false
    /// a list's row at the screen's foot stays there (`KitMenuPlacement`)
    var keepsLowSource = false
    /// a tab of a bar at the screen's foot does not move: the menu stands over it
    var staysPut = false
    /// the right click's place in the window
    var pointer: CGPoint?
    /// a custom line, or the bar, open from the start, for pictures of it
    var opened: String?
    let entries: [KitMenuEntry]
    let onDismiss: () -> Void
    /// a line acted and the menu goes where it stands: the view under the copy is shown again at once
    var onLeave: () -> Void = {}
    @ViewBuilder let lifted: () -> Lifted

    @Environment(\.colorScheme) private var colorScheme
    @Environment(KitMenuKeys.self) private var keys: KitMenuKeys?
    @State private var panelSize: CGSize = .zero
    @State private var barSize: CGSize = .zero
    /// the bar grown into a panel, the menu's lines away
    @State private var isBarOpen = false
    /// where the pieces and the row stood as a line took the whole panel, or the bar opened
    @State private var locked: KitMenuPlacement.Result?
    /// where the panel stands now, once it has a size: what a line taking the whole panel fixes it at (a closure made
    /// in an earlier drawing would hold an older place)
    @State private var current = KitMenuPlacementBox()
    @State private var isShown = false
    /// going after an act: the copy fades where it stands, not sent back
    @State private var isLeaving = false
    @State private var scroll = ScrollPosition(edge: .top)

    var body: some View {
        // the safe area, read before it is ignored: a reader that ignores it is told of none
        GeometryReader { safe in
            GeometryReader { geometry in
                let insets = safe.safeAreaInsets
                let space = geometry.frame(in: .global)
                let source = source.offsetBy(dx: -space.minX, dy: -space.minY)
                let room = CGRect(
                    x: insets.leading,
                    y: insets.top + SharedStyle.Space.x8,
                    width: max(0, geometry.size.width - insets.leading - insets.trailing),
                    height: max(0, geometry.size.height - insets.top - insets.bottom - SharedStyle.Space.x16)
                )
                let bounds = staysPut ? room.union(source) : room
                let place = placed(source, pointer.map { CGPoint(x: $0.x - space.minX, y: $0.y - space.minY) }, in: bounds)
                // the lowest piece's foot and the room under it, which is more than the screen once they do not fit
                let foot = isBarOpen
                    ? max(place.barOrigin.y + barSize.height, pointer == nil ? source.maxY + place.sourceShift : 0)
                    : place.panelOrigin.y + panelSize.height
                let extent = foot + geometry.size.height - bounds.maxY
                let opening = keys?.isOverKeyboard == true && pointer == nil && !isBarOpen
                    ? KitMenuPlacement.opening(place, panel: panelSize, bar: barSize, in: bounds) : 0
                ZStack(alignment: .topLeading) {
                    Color.black.opacity(isShown ? SharedStyle.Dim.menu(colorScheme) : 0)
                        .ignoresSafeArea()
                    ScrollView {
                        ZStack(alignment: .topLeading) {
                            Color.clear
                                .frame(width: geometry.size.width, height: max(geometry.size.height, extent))
                                .contentShape(Rectangle())
                                .onTapGesture(perform: close)
                                .accessibilityLabel(String(localized: "Kit.menu.close", defaultValue: "Close menu"))
                                .accessibilityAddTraits(.isButton)
                            if pointer == nil {
                                lifted()
                                    .frame(width: source.width, height: source.height)
                                    .offset(x: source.minX, y: source.minY + (isShown || isLeaving ? place.sourceShift : 0))
                                    .opacity(isLeaving ? 0 : 1)
                                    .allowsHitTesting(true)
                            }
                            pieces(place, width: bounds.width - 2 * SharedStyle.Space.x8, holdsBar: opening > 0)
                        }
                    }
                    .scrollPosition($scroll)
                    .scrollBounceBehavior(.basedOnSize)
                    .scrollIndicators(.hidden)
                    .ignoresSafeArea()
                }
                .onChange(of: opening) { _, opening in
                    withAnimation(SharedStyle.Motion.menu) { scroll.scrollTo(y: opening) }
                }
            }
            .ignoresSafeArea()
        }
        .onAppear {
            keys?.onEscape = close
            withAnimation(SharedStyle.Motion.menu) { isShown = true }
        }
        .onChange(of: isSized) {
            if let opened, opened == bar?.id, !isBarOpen { openBar() }
        }
        .accessibilityAction(.escape, close)
    }

    private var bar: KitMenuEntry? {
        entries.first { if case .bar = $0 { true } else { false } }
    }

    private var isSized: Bool {
        panelSize != .zero && (bar == nil || barSize != .zero)
    }

    private func placed(_ source: CGRect, _ pointer: CGPoint?, in bounds: CGRect) -> KitMenuPlacement.Result {
        if isBarOpen {
            let shift = locked?.sourceShift ?? 0
            var place = pointer == nil
                ? KitMenuPlacement.place(source: source.offsetBy(dx: 0, dy: shift), panel: .zero, bar: barSize, in: bounds, trailing: trailing)
                : KitMenuPlacement.Result(
                    sourceShift: 0, panelOrigin: .zero, barOrigin: KitMenuPlacement.grown(from: locked?.barOrigin ?? .zero, panel: barSize, in: bounds)
                )
            place.sourceShift += shift
            place.panelOrigin = locked?.panelOrigin ?? place.panelOrigin
            return place
        }
        guard let locked else {
            return current.kept(
                pointer.map { KitMenuPlacement.place(pointer: $0, panel: panelSize, bar: barSize, in: bounds) }
                    ?? KitMenuPlacement.place(source: source, panel: panelSize, bar: barSize, in: bounds, trailing: trailing, keepsLow: keepsLowSource),
                sized: isSized
            )
        }
        var place = locked
        let foot = pointer?.y ?? source.minY + locked.sourceShift - SharedStyle.Space.x8
        place.panelOrigin = KitMenuPlacement.grown(from: locked.panelOrigin, panel: panelSize, in: bounds, foot: foot)
        return place
    }

    /// the bar and the panel, one menu to VoiceOver; `holdsBar`: the bar stays in its place as the rest scrolls
    private func pieces(_ place: KitMenuPlacement.Result, width: CGFloat, holdsBar: Bool) -> some View {
        let isUp = isShown && isSized
        let scale = isShown || isLeaving ? 1 : (pointer == nil ? 0.6 : 0.9)
        let showsPanel = !isBarOpen
        let showsBar = isBarOpen || locked == nil
        return ZStack(alignment: .topLeading) {
            KitMenuPanel(
                entries: entries.filter { $0.id != bar?.id },
                maxWidth: max(0, width),
                opened: opened,
                onNaturalSize: { panelSize = $0 },
                onExpand: { locked = $0 ? current.place : nil },
                onAct: leave,
                onDismiss: close
            )
            .scaleEffect(scale, anchor: trailing ? .topTrailing : .topLeading)
            .opacity(isUp && showsPanel ? 1 : 0)
            .allowsHitTesting(showsPanel)
            .accessibilityHidden(!showsPanel)
            .offset(x: place.panelOrigin.x, y: place.panelOrigin.y)
            if case .bar(_, let line) = bar {
                KitMenuBar(isExpanded: isBarOpen, onExpand: openBar, onAct: leave, onSize: resizeBar) { line }
                    .frame(width: max(0, width), alignment: .leading)
                    .scaleEffect(scale, anchor: .bottomLeading)
                    .opacity(isUp && showsBar ? 1 : 0)
                    .allowsHitTesting(showsBar)
                    .accessibilityHidden(!showsBar)
                    .visualEffect { [y = place.barOrigin.y] bar, geometry in
                        bar.offset(y: holdsBar ? max(0, y - geometry.frame(in: .scrollView).minY) : 0)
                    }
                    .offset(x: place.barOrigin.x, y: place.barOrigin.y)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
    }

    /// the bar opens into a panel, or gives the menu's lines back; the keys are its field's while it is open
    private func openBar() {
        keys?.lit = nil
        keys?.takesTyping = !isBarOpen
        withAnimation(SharedStyle.Motion.menu) {
            locked = isBarOpen ? nil : current.place
            isBarOpen.toggle()
        }
    }

    private func resizeBar(_ size: CGSize) {
        withAnimation(barSize == .zero ? nil : SharedStyle.Motion.menu) { barSize = size }
    }

    /// after an act that opens something else or acts on the row (telegram's dismissWithoutContent): the view is shown
    /// at once, the copy and the menu fade where they stand, none slides back
    private func leave() {
        guard !isLeaving else { return }
        onLeave()
        withAnimation(SharedStyle.Motion.fade) {
            isLeaving = true
            isShown = false
        }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(180))
            onDismiss()
        }
    }

    /// Esc or a tap on the ground: the copy goes back where it stood and the menu shrinks away
    private func close() {
        withAnimation(SharedStyle.Motion.fade) {
            isShown = false
            scroll.scrollTo(edge: .top)
        }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(180))
            onDismiss()
        }
    }
}
