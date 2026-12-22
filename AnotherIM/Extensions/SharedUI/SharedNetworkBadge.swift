import SwiftUI

/// The network's mark on a disc of its colour, at the top left of a
/// picture `side` wide: centred on a round picture's edge, ringed in the
/// ground's colour (anotherim-js views/avatar.ts `.net`).
struct SharedNetworkBadge: View {
    let network: ChatNetwork
    let side: CGFloat
    let isRoom: Bool

    private static let ring: CGFloat = 1.5

    var body: some View {
        let size = min(max(side * 0.3, 12), 24)
        let inset = max(side * 0.1464 - size / 2 - Self.ring, -1)
        Image(systemName: network.symbol)
            .font(SharedStyle.Fonts.shapeGlyph(size * 0.52, weight: .bold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(network.color, in: Circle())
            .overlay(Circle().strokeBorder(SharedStyle.Colors.Background.light, lineWidth: Self.ring).padding(-Self.ring))
            .offset(x: inset, y: inset)
            .accessibilityLabel(network.label(isRoom: isRoom))
    }
}
