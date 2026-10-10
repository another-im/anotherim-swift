import SwiftUI

/// The line between the chat list and the open chat, draggable: anotherim-js's
/// `<aim-pane-divider>` (pane-divider.ts, AppShell.qml's divider). A 1pt
/// hairline with a 7px grip over it, tinted while the pointer is on it or
/// it is dragged, the left-right cursor on the Mac; the arrow keys move it
/// by 16px. It only reports widths: DesktopScreen keeps the width, and
/// nothing here measures itself, so a drag cannot feed back into layout.
struct DesktopPaneDivider: View {
    /// The list's width as drawn now.
    let width: CGFloat
    /// The window's width and the list's least, for the clamp.
    let window: CGFloat
    let minimum: CGFloat
    /// A width while dragging; the final one, to keep, at the end.
    let onDrag: (CGFloat) -> Void
    let onCommit: (CGFloat) -> Void

    @State private var drag: DesktopListWidth.Drag?
    @State private var isHovered = false

    var body: some View {
        Rectangle()
            .fill(SharedStyle.Colors.Shape.separator)
            .frame(width: 1)
            .overlay {
                grip
            }
            .ignoresSafeArea()
            .zIndex(1)
    }

    private var grip: some View {
        Rectangle()
            .fill(isHovered || drag != nil ? SharedStyle.Colors.Elements.active.opacity(0.25) : .clear)
            .frame(width: SharedStyle.Platform.web(7))
            .contentShape(Rectangle())
            // Every move, not once on entering: UIKit sets the arrow back
            // as the pointer moves over the views under the grip.
            .onContinuousHover { phase in
                switch phase {
                case .active:
                    isHovered = true
                    MacResizeCursor.shown(true)

                case .ended:
                    isHovered = false
                    MacResizeCursor.shown(drag != nil)
                }
            }
            .onDisappear { MacResizeCursor.shown(false) }
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .global)
                    .onChanged { value in
                        var current = drag ?? DesktopListWidth.Drag(startWidth: width)
                        let next = current.width(at: value.translation.width, window: window, minimum: minimum)
                        drag = current
                        MacResizeCursor.shown(true)
                        onDrag(next)
                    }
                    .onEnded { value in
                        var current = drag ?? DesktopListWidth.Drag(startWidth: width)
                        onCommit(current.width(at: value.translation.width, window: window, minimum: minimum))
                        drag = nil
                        MacResizeCursor.shown(isHovered)
                    }
            )
            .focusable()
            .onKeyPress(.leftArrow) { step(-1) }
            .onKeyPress(.rightArrow) { step(1) }
            .accessibilityElement()
            .accessibilityLabel(String(localized: "Desktop.resizeList", defaultValue: "Resize the chat list"))
            .accessibilityValue(Text(verbatim: "\(Int(width))"))
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: _ = step(1)
                case .decrement: _ = step(-1)
                @unknown default: break
                }
            }
    }

    private func step(_ sign: CGFloat) -> KeyPress.Result {
        onCommit(DesktopListWidth.clamp(width + sign * DesktopListWidth.keyStep, window: window, minimum: minimum))
        return .handled
    }
}

/// The Mac's left-right resize cursor over the divider. Catalyst's SwiftUI
/// has no `pointerStyle` (PointerStyle is unavailable on iOS, Catalyst
/// included), so it is AppKit's NSCursor through the Objective-C runtime,
/// as MacWindowChrome reaches the window buttons; nothing on iOS, where the
/// pointer keeps its own shape.
@MainActor
enum MacResizeCursor {
    #if targetEnvironment(macCatalyst)
        private static var showing = false
    #endif

    /// Sets the resize cursor (again: UIKit may have put the arrow back),
    /// or the arrow once when it was ours.
    static func shown(_ shown: Bool) {
        #if targetEnvironment(macCatalyst)
            guard shown || showing, let cursorClass = NSClassFromString("NSCursor") as? NSObject.Type else { return }
            let name = shown ? "resizeLeftRightCursor" : "arrowCursor"
            guard let cursor = cursorClass.perform(NSSelectorFromString(name))?.takeUnretainedValue() as? NSObject
            else { return }
            cursor.perform(NSSelectorFromString("set"))
            showing = shown
        #endif
    }
}
