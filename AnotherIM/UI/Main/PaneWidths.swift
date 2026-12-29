import SwiftUI

/// The wide window's columns as wide as they were dragged, kept within what the window has room for: the chat keeps
/// `chatLeast`, the panel at the right lies over the chat when even its least does not fit beside it.
struct PaneWidths: Equatable {
    static let standard: CGFloat = 320
    /// under it a row's name and time, and the tabs' bar, have no room
    static let least: CGFloat = 260
    /// a row's two lines gain nothing past it
    static let listMost: CGFloat = 480
    static let chatLeast: CGFloat = 440

    let list: CGFloat
    let panel: CGFloat
    let panelFits: Bool
    let listRange: ClosedRange<CGFloat>
    let panelRange: ClosedRange<CGFloat>

    /// `list` and `panel` as they were left
    init(window: CGFloat, list keptList: CGFloat, panel keptPanel: CGFloat, showsPanel: Bool) {
        let rule = SharedStyle.Size.hairline
        let shared = window - SharedStyle.Rail.width - 2 * rule
        // a window too narrow for the chat's least leaves the list its standard, as it always was
        let listMost = max(Self.standard, min(Self.listMost, shared - Self.chatLeast))
        list = keptList.clamped(to: Self.least ... listMost)
        let pane = shared - list
        let room = pane - Self.chatLeast - rule
        panelFits = room >= Self.least
        panelRange = Self.least ... (panelFits ? room : max(Self.standard, pane / 2))
        panel = keptPanel.clamped(to: panelRange)
        listRange = Self.least ... (showsPanel && panelFits ? max(list, min(listMost, list + room - panel)) : listMost)
    }

    /// The least window for the panel beside the chat: the list as it stands, the panel no wider than its standard,
    /// the rest of it taken only from room there is.
    func windowLeast(panel keptPanel: CGFloat) -> CGFloat {
        SharedStyle.Rail.width + list + Self.chatLeast + keptPanel.clamped(to: Self.least ... Self.standard) + 3 * SharedStyle.Size.hairline
    }
}

private extension CGFloat {
    func clamped(to range: ClosedRange<CGFloat>) -> CGFloat {
        Swift.min(Swift.max(self, range.lowerBound), range.upperBound)
    }
}

/// The rule beside a column, dragged to make the column wider or narrower; two clicks give the standard width back.
struct PaneDivider: View {
    let label: String
    let width: CGFloat
    let range: ClosedRange<CGFloat>
    let grounds: PaneDrag.Grounds
    /// the column stands after the rule, so a drag to the right makes it narrower
    var isBeforeColumn = false
    /// the drag over or broken off, or a width set at once; none is the standard one
    let onSet: (CGFloat?) -> Void

    @GestureState private var isDragged = false
    @State private var drag = PaneDrag()
    @Environment(\.layoutDirection) private var layoutDirection

    static let hitWidth: CGFloat = SharedStyle.isMac ? 7 : 20
    static let step: CGFloat = 16

    var body: some View {
        PaneSeparator()
            .opacity(isDragged ? 0 : 1)
            .overlay {
                PaneDragHost(drag: drag)
                    .ignoresSafeArea()
            }
            .overlay {
                Color.clear
                    .frame(width: Self.hitWidth)
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) { onSet(nil) }
                    .gesture(gesture)
                    .columnResizeCursor()
                    .accessibilityElement()
                    .accessibilityLabel(label)
                    .accessibilityValue(Text(verbatim: "\(Int(width))"))
                    .accessibilityAdjustableAction { direction in
                        onSet(Self.width(width, moved: direction == .increment ? Self.step : -Self.step, in: range))
                    }
            }
            .zIndex(1)
            // heard for a drag the system breaks off too, which has no end of its own
            .onChange(of: isDragged) { _, isDragged in
                guard !isDragged, let reached = drag.width else { return }
                drag.end()
                onSet(reached)
            }
            .onDisappear { drag.end() }
    }

    private var gesture: some Gesture {
        DragGesture(minimumDistance: 2, coordinateSpace: .global)
            .updating($isDragged) { _, isDragged, _ in isDragged = true }
            .onChanged { value in
                let isInverted = isBeforeColumn != (layoutDirection == .rightToLeft)
                let next = Self.width(width, moved: isInverted ? -value.translation.width : value.translation.width, in: range)
                #if targetEnvironment(macCatalyst)
                    // the pointer has left the line's own place
                    NSCursor.columnResize.set()
                #endif
                guard next != drag.width else { return }
                drag.move(isInverted ? width - next : next - width, to: next, grounds: grounds)
            }
    }

    static func width(_ width: CGFloat, moved: CGFloat, in range: ClosedRange<CGFloat>) -> CGFloat {
        (width + moved).rounded().clamped(to: range)
    }
}

private extension View {
    @ViewBuilder func columnResizeCursor() -> some View {
        #if targetEnvironment(macCatalyst)
            onContinuousHover { phase in
                switch phase {
                case .active: NSCursor.columnResize.set()
                case .ended: NSCursor.arrow.set()
                }
            }
        #else
            self
        #endif
    }
}
