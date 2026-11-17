import Observation
import SwiftUI
import UIKit

/// The text size the reader picked (Settings › Interface), over the
/// platform's own: one factor every `SharedStyle.Fonts` font is drawn at.
///
/// The type scale is an iPhone's (body1 is SF Rounded 18 beside a 17pt
/// body). On the iPhone it stays so and follows Dynamic Type; the step
/// scales on top. The Mac, and an iPad, whose wide window is the Mac's,
/// draw each size of it at the Mac's own (`MacType`): a message's words at
/// 15pt where the iPhone's are 16, a preview at 13, a time at 11, as
/// anotherim-js's desktop window sets them beside its compact elements
/// (`SharedStyle.isMac`). A Mac scales them by its system's body size over
/// its default 13pt, so its own text size setting carries; an iPad keeps
/// Dynamic Type over them.
///
/// Observed: a font read in a view's body is read through `shared`, so
/// every view drawn with one is drawn again when the step changes, in
/// place, nothing reset.
@MainActor
@Observable
final class TextScale {
    static let shared = TextScale()

    /// The steps offered, as factors over the platform's size.
    nonisolated static let steps: [Double] = [0.8, 0.9, 1, 1.1, 1.2, 1.35, 1.5]
    nonisolated static let defaultStep: Double = 1
    nonisolated static let defaultsKey = "AppTextSize"

    /// The reader's step.
    private(set) var step: Double
    /// The factor the type scale is drawn at: the platform's, by the step.
    private(set) var factor: Double
    /// The fonts at `factor`, made once per change.
    private(set) var fonts: SharedStyle.FontSet

    /// The type follows Dynamic Type (`relativeTo`): the iPhone's and the
    /// iPad's. The Mac's sizes are fixed, its base read from the system.
    nonisolated static var followsDynamicType: Bool {
        !ProcessInfo.processInfo.isMacCatalystApp
    }

    private init(defaults: UserDefaults = .standard) {
        let step = Self.stored(in: defaults)
        let factor = Self.platformFactor * step
        self.step = step
        self.factor = factor
        fonts = SharedStyle.FontSet(factor: factor, followsDynamicType: Self.followsDynamicType, macType: Self.usesMacType)
        // The system's text size changed: on the Mac its body size, and
        // the sizes drawn once from Dynamic Type (the system body, the
        // composer's) everywhere.
        NotificationCenter.default.addObserver(
            forName: UIContentSizeCategory.didChangeNotification,
            object: nil,
            queue: .main
        ) { _ in
            MainActor.assumeIsolated { TextScale.shared.redraw(force: true) }
        }
    }

    /// Elements drawn beside the text (avatars, the tiles' glyphs) grow and
    /// shrink with the reader's step alone: at the default they keep their
    /// designed size, the platform's text fitted to them.
    var elementFactor: CGFloat {
        CGFloat(step)
    }

    /// The step picked (`AppEnvironment.setTextSize`, which keeps it).
    func setStep(_ step: Double) {
        let step = Self.clamped(step)
        guard step != self.step else { return }
        self.step = step
        redraw()
    }

    private func redraw(force: Bool = false) {
        let factor = Self.platformFactor * step
        guard force || factor != self.factor else { return }
        self.factor = factor
        fonts = SharedStyle.FontSet(factor: factor, followsDynamicType: Self.followsDynamicType, macType: Self.usesMacType)
    }

    /// The step kept in `defaults` (a launch argument's string too:
    /// `-AppTextSize 1.2`), the default where none is.
    nonisolated static func stored(in defaults: UserDefaults) -> Double {
        guard defaults.object(forKey: defaultsKey) != nil else { return defaultStep }
        return clamped(defaults.double(forKey: defaultsKey))
    }

    /// The nearest step offered.
    nonisolated static func clamped(_ step: Double) -> Double {
        steps.min { abs($0 - step) < abs($1 - step) } ?? defaultStep
    }

    /// The iPhone's body size, which the type scale was drawn beside.
    nonisolated static let phoneBodySize: CGFloat = 17
    /// The Mac's (NSFont.systemFontSize), which `MacType`'s sizes are drawn beside.
    nonisolated static let macBodySize: CGFloat = 13

    /// The Mac's sizes in place of the iPhone's: the Mac's and an iPad's
    /// (and a simulator's drawn at the Mac's measure, `SharedStyle.isMac`).
    static var usesMacType: Bool {
        SharedStyle.isMac || UIDevice.current.userInterfaceIdiom == .pad
    }

    /// 1 but on the Mac, where it is the system's own body size over its
    /// default 13pt: its text size setting, carried.
    static var platformFactor: Double {
        if ProcessInfo.processInfo.isMacCatalystApp {
            // A body as big as a phone's is not the Mac's measure (not
            // optimised for the Mac): the Mac's default then.
            let body = UIFont.preferredFont(forTextStyle: .body).pointSize
            return Double((body < phoneBodySize ? body : macBodySize) / macBodySize)
        }
        return 1
    }
}

/// The Mac's type: each size of the iPhone's scale at the Mac's own, the
/// sizes anotherim-js's desktop window draws (theme.css: 14px words, 12px
/// small, 11px tiny), a point over them for the text and the previews (the
/// user, 2026-11-16: "maybe to increase font in mac?"). Sizes between two
/// are drawn between them; past the ends, in the end's proportion.
enum MacType {
    /// The iPhone's size and the Mac's: sub2, sub1, body4, body3, body2
    /// (a message, a row's name), body1 (the composer, the search), head2
    /// and the icons, head1.
    nonisolated static let sizes: [(phone: CGFloat, mac: CGFloat)] = [
        (8, 8), (11, 10.5), (12, 11), (14, 13), (16, 15), (18, 16), (20, 18), (34, 28)
    ]

    nonisolated static func size(_ phone: CGFloat) -> CGFloat {
        guard let first = sizes.first, let last = sizes.last else { return phone }
        if phone <= first.phone { return phone * first.mac / first.phone }
        if phone >= last.phone { return phone * last.mac / last.phone }
        for (low, high) in zip(sizes, sizes.dropFirst()) where phone <= high.phone {
            let along = (phone - low.phone) / (high.phone - low.phone)
            return low.mac + (high.mac - low.mac) * along
        }
        return phone
    }
}

/// The app's root: a text with no font of its own is drawn in the system
/// body at the text size (`SharedStyle.Fonts.systemBody`), as one drawn
/// with a `SharedStyle.Fonts` font is.
struct TextScaleBody: ViewModifier {
    func body(content: Content) -> some View {
        content.font(SharedStyle.Fonts.systemBody)
    }
}
