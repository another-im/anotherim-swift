import Observation
import SwiftUI
import UIKit

/// The text size the reader picked (Settings › Interface), over the
/// system's own: steps of Dynamic Type above or below the system's size.
/// The type is the system's text styles, so a step moves every text as the
/// system's setting would (`TextScaleBody`).
///
/// Observed: read in a view's body, so every view is drawn again when the
/// step or the system's size changes, in place, nothing reset.
@MainActor
@Observable
final class TextScale {
    static let shared = TextScale()

    /// The steps offered: two sizes under the system's, it, four over.
    nonisolated static let steps: [Double] = [0.8, 0.9, 1, 1.1, 1.2, 1.35, 1.5]
    nonisolated static let defaultStep: Double = 1
    nonisolated static let defaultsKey = "AppTextSize"

    /// The reader's step.
    private(set) var step: Double
    /// The system's size, moved by the step.
    private(set) var contentSizeCategory: UIContentSizeCategory

    /// The system has Dynamic Type: the iPhone's and the iPad's, not the Mac's.
    nonisolated static var followsDynamicType: Bool {
        !ProcessInfo.processInfo.isMacCatalystApp
    }

    private init(defaults: UserDefaults = .standard) {
        let step = Self.stored(in: defaults)
        self.step = step
        contentSizeCategory = Self.category(UIApplication.shared.preferredContentSizeCategory, movedBy: step)
        NotificationCenter.default.addObserver(
            forName: UIContentSizeCategory.didChangeNotification,
            object: nil,
            queue: .main
        ) { _ in
            MainActor.assumeIsolated { TextScale.shared.redraw() }
        }
    }

    var dynamicTypeSize: DynamicTypeSize {
        DynamicTypeSize(contentSizeCategory) ?? .large
    }

    /// The Mac's factor over `MacType`'s sizes: its system's body size over
    /// its default 13pt, so its own text size setting carries, by the step.
    var macFactor: CGFloat {
        let body = UIFont.preferredFont(forTextStyle: .body).pointSize
        let system = ProcessInfo.processInfo.isMacCatalystApp && body < 17 ? body / MacType.systemBody : 1
        return system * CGFloat(step)
    }

    /// Elements drawn beside the text (avatars, the tiles' glyphs) grow and
    /// shrink with the reader's step: at the default they keep their size.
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

    private func redraw() {
        let category = Self.category(UIApplication.shared.preferredContentSizeCategory, movedBy: step)
        guard category != contentSizeCategory else { return }
        contentSizeCategory = category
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

    nonisolated static let categories: [UIContentSizeCategory] = [
        .extraSmall, .small, .medium, .large, .extraLarge, .extraExtraLarge, .extraExtraExtraLarge,
        .accessibilityMedium, .accessibilityLarge, .accessibilityExtraLarge,
        .accessibilityExtraExtraLarge, .accessibilityExtraExtraExtraLarge
    ]

    /// `system` as many sizes up or down as `step` is from the default, kept within the system's range.
    nonisolated static func category(_ system: UIContentSizeCategory, movedBy step: Double) -> UIContentSizeCategory {
        let base = categories.firstIndex(of: system) ?? 3
        let move = (steps.firstIndex(of: clamped(step)) ?? 2) - (steps.firstIndex(of: defaultStep) ?? 2)
        return categories[min(max(base + move, 0), categories.count - 1)]
    }
}

/// The Mac's type: each of the system's styles at the Mac's own size, the
/// sizes anotherim-js's desktop window draws (theme.css: 14px words, 12px
/// small, 11px tiny), a point over them for the text and the previews (the
/// user, 2026-11-16: "maybe to increase font in mac?"; 2026-11-18, of the
/// system's own Mac sizes: larger). Sizes between two are drawn between
/// them; past the ends, in the end's proportion.
enum MacType {
    /// The Mac's own body size (NSFont.systemFontSize).
    nonisolated static let systemBody: CGFloat = 13

    /// The iPhone's size and the Mac's.
    nonisolated static let sizes: [(phone: CGFloat, mac: CGFloat)] = [
        (8, 8), (11, 10.5), (12, 11), (14, 13), (16, 15), (18, 16), (20, 18), (34, 28)
    ]

    /// A style's size on the iPhone at the default Dynamic Type size.
    nonisolated static func phoneSize(_ style: Font.TextStyle) -> CGFloat {
        switch style {
        case .largeTitle: 34
        case .title: 28
        case .title2: 22
        case .title3: 20
        case .headline, .body: 17
        case .callout: 16
        case .subheadline: 15
        case .footnote: 13
        case .caption: 12
        case .caption2: 11
        default: 17
        }
    }

    nonisolated static func size(_ style: Font.TextStyle) -> CGFloat {
        size(phoneSize(style))
    }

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

/// The app's root: every text at the reader's text size. On the Mac a text
/// with no font of its own is drawn in our body, as one with a name is.
struct TextScaleBody: ViewModifier {
    func body(content: Content) -> some View {
        if SharedStyle.isMac {
            content.font(SharedStyle.Fonts.body)
        } else {
            content.dynamicTypeSize(TextScale.shared.dynamicTypeSize)
        }
    }
}
