import UIKit

@MainActor
struct ChatItemModel {
    @MainActor
    struct Configuration {
        let alignment: ChatItemAlignment

        let pinningType: ChatItemPinningType?

        let preferredSize: CGSize

        let calculatedSize: CGSize?

        let interItemSpacing: CGFloat
    }

    let id: UUID

    var preferredSize: CGSize

    var offsetY: CGFloat = .zero

    var calculatedSize: CGSize?

    var calculatedOnce: Bool = false

    var alignment: ChatItemAlignment

    var pinningType: ChatItemPinningType?

    var interItemSpacing: CGFloat

    var size: CGSize {
        guard let calculatedSize else { return preferredSize }
        return calculatedSize
    }

    var frame: CGRect {
        CGRect(origin: CGPoint(x: .zero, y: offsetY), size: size)
    }

    // MARK: - Constructor

    init(id: UUID = UUID(), with configuration: Configuration) {
        self.id = id
        alignment = configuration.alignment
        preferredSize = configuration.preferredSize
        interItemSpacing = configuration.interItemSpacing
        calculatedSize = configuration.calculatedSize
        calculatedOnce = configuration.calculatedSize != nil
        pinningType = configuration.pinningType
    }

    // MARK: - Methods

    // We are just resetting `calculatedSize` if needed as the actual size will be found in
    // `invalidationContext(forPreferredLayoutAttributes:, withOriginalAttributes:)`.
    // It is important for the rotation to keep previous frame size.
    nonisolated mutating func resetSize() {
        guard let calculatedSize else { return }
        self.calculatedSize = nil
        preferredSize = calculatedSize
    }
}
