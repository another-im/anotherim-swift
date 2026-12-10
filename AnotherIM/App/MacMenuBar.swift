import UIKit

/// the mac's menu bar icon, as anotherim-js's tray: the logo, a dot while something is unread,
/// a menu with the window, the status of every account and quit.
/// appkit is not in catalyst's api but is loaded in the process, so it is called by name
@MainActor
final class MacMenuBar: NSObject {
    enum Status: String, CaseIterable {
        case available, away, dnd, offline

        var title: String {
            switch self {
            case .available: String(localized: .contactsPresenceOnline)
            case .away: String(localized: .contactInfoPresenceAway)
            case .dnd: String(localized: .contactInfoPresenceDoNotDisturb)
            case .offline: String(localized: "Contacts.Presence.offline", defaultValue: "Offline")
            }
        }
    }

    private let onStatus: (Status) -> Void
    private var item: NSObject?
    private var toggle: NSObject?
    private var hasUnread = false

    init(onStatus: @escaping (Status) -> Void) {
        self.onStatus = onStatus
    }

    var isShown: Bool { item != nil }

    func show(_ on: Bool) {
        #if targetEnvironment(macCatalyst)
        guard on != isShown, let bar = Self.statusBar else { return }
        if on {
            item = Self.makeItem(in: bar)
            item?.setValue(makeMenu(), forKey: "menu")
            draw()
        } else if let item {
            bar.perform(NSSelectorFromString("removeStatusItem:"), with: item)
            self.item = nil
            toggle = nil
        }
        #endif
    }

    func setUnread(_ value: Bool) {
        guard value != hasUnread else { return }
        hasUnread = value
        draw()
    }

    private func draw() {
        guard let button = item?.value(forKey: "button") as? NSObject,
              let image = Self.nsImage(Self.glyph(dot: hasUnread))
        else { return }
        button.setValue(image, forKey: "image")
    }

    // MARK: - menu

    private func makeMenu() -> NSObject? {
        guard let menu = Self.make("NSMenu") else { return nil }
        menu.setValue(self, forKey: "delegate")
        toggle = addItem(to: menu, title: "", action: #selector(toggleWindow))
        if let status = Self.make("NSMenuItem"), let submenu = Self.make("NSMenu") {
            status.setValue(String(localized: "MenuBar.status", defaultValue: "Status"), forKey: "title")
            for (index, value) in Status.allCases.enumerated() {
                addItem(to: submenu, title: value.title, action: #selector(pickStatus(_:)))?.setValue(index, forKey: "tag")
            }
            status.setValue(submenu, forKey: "submenu")
            menu.perform(NSSelectorFromString("addItem:"), with: status)
        }
        if let separator = (NSClassFromString("NSMenuItem") as AnyObject?)?.value(forKey: "separatorItem") {
            menu.perform(NSSelectorFromString("addItem:"), with: separator)
        }
        addItem(to: menu, title: String(localized: "MenuBar.quit", defaultValue: "Quit"), action: #selector(quit))
        return menu
    }

    @discardableResult
    private func addItem(to menu: NSObject, title: String, action: Selector) -> NSObject? {
        guard let item = Self.make("NSMenuItem") else { return nil }
        item.setValue(title, forKey: "title")
        item.setValue(self, forKey: "target")
        let setAction = NSSelectorFromString("setAction:")
        if let implementation = item.method(for: setAction) {
            typealias SetAction = @convention(c) (AnyObject, Selector, Selector) -> Void
            unsafeBitCast(implementation, to: SetAction.self)(item, setAction, action)
        }
        menu.perform(NSSelectorFromString("addItem:"), with: item)
        return item
    }

    /// nsmenudelegate: the window item's words as the window stands when the menu opens
    @objc func menuNeedsUpdate(_ menu: AnyObject) {
        toggle?.setValue(
            Self.isWindowOnScreen
                ? String(localized: "MenuBar.hideWindow", defaultValue: "Hide window")
                : String(localized: "MenuBar.showWindow", defaultValue: "Show window"),
            forKey: "title"
        )
    }

    @objc private func toggleWindow() {
        guard let app = Self.application else { return }
        if Self.isWindowOnScreen {
            app.perform(NSSelectorFromString("hide:"), with: nil)
            return
        }
        app.perform(NSSelectorFromString("unhide:"), with: nil)
        for window in Self.windows where window.value(forKey: "miniaturized") as? Bool == true {
            window.perform(NSSelectorFromString("deminiaturize:"), with: nil)
        }
        let hasWindow = UIApplication.shared.connectedScenes.contains { $0.activationState != .unattached }
        if !hasWindow {
            UIApplication.shared.requestSceneSessionActivation(UIApplication.shared.openSessions.first, userActivity: nil, options: nil)
        }
        app.perform(NSSelectorFromString("activate"))
    }

    @objc private func pickStatus(_ sender: NSObject) {
        guard let index = sender.value(forKey: "tag") as? Int, Status.allCases.indices.contains(index) else { return }
        onStatus(Status.allCases[index])
    }

    @objc private func quit() {
        Self.application?.perform(NSSelectorFromString("terminate:"), with: nil)
    }

    // MARK: - appkit by name

    private static var application: NSObject? {
        (NSClassFromString("NSApplication") as AnyObject?)?.value(forKey: "sharedApplication") as? NSObject
    }

    private static var statusBar: NSObject? {
        (NSClassFromString("NSStatusBar") as AnyObject?)?.value(forKey: "systemStatusBar") as? NSObject
    }

    private static var windows: [NSObject] {
        application?.value(forKey: "windows") as? [NSObject] ?? []
    }

    /// shown, not hidden and not minimised
    private static var isWindowOnScreen: Bool {
        guard application?.value(forKey: "hidden") as? Bool == false else { return false }
        return windows.contains { $0.value(forKey: "visible") as? Bool == true && $0.value(forKey: "miniaturized") as? Bool == false }
    }

    private static func make(_ className: String) -> NSObject? {
        (NSClassFromString(className) as? NSObject.Type)?.init()
    }

    private static func makeItem(in bar: NSObject) -> NSObject? {
        let selector = NSSelectorFromString("statusItemWithLength:")
        guard let implementation = bar.method(for: selector) else { return nil }
        typealias Make = @convention(c) (AnyObject, Selector, CGFloat) -> NSObject?
        // nsvariablestatusitemlength
        return unsafeBitCast(implementation, to: Make.self)(bar, selector, -1)
    }

    /// an nsimage from a uiimage, drawn by the menu bar in its own colour
    private static func nsImage(_ image: UIImage) -> NSObject? {
        guard let data = image.pngData(),
              let rep = (NSClassFromString("NSBitmapImageRep") as AnyObject?)?
              .perform(NSSelectorFromString("imageRepWithData:"), with: data)?.takeUnretainedValue(),
              let result = make("NSImage")
        else { return nil }
        result.perform(NSSelectorFromString("addRepresentation:"), with: rep)
        result.setValue(NSValue(cgSize: image.size), forKey: "size")
        result.setValue(true, forKey: "template")
        return result
    }

    /// the logo, and anotherim-js's dot at the bottom right with a clear ring round it
    static func glyph(dot: Bool) -> UIImage {
        let side: CGFloat = 18
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        return UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { context in
            UIImage(named: "menuBarGlyph")?.draw(in: CGRect(x: 0, y: 0, width: side, height: side))
            guard dot else { return }
            let radius = side * 5 / 32
            let center = CGPoint(x: side - radius - side / 64, y: side - radius - side / 64)
            let gap = side / 32
            context.cgContext.setBlendMode(.clear)
            context.cgContext.fillEllipse(in: CGRect(x: center.x - radius - gap, y: center.y - radius - gap, width: 2 * (radius + gap), height: 2 * (radius + gap)))
            context.cgContext.setBlendMode(.normal)
            UIColor.black.setFill()
            context.cgContext.fillEllipse(in: CGRect(x: center.x - radius, y: center.y - radius, width: 2 * radius, height: 2 * radius))
        }
    }
}
