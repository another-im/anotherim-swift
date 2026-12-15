import SwiftUI

/// A corner the small video stands in.
enum CallTileCorner: CaseIterable {
    case topLeading
    case topTrailing
    case bottomLeading
    case bottomTrailing

    var isTop: Bool {
        self == .topLeading || self == .topTrailing
    }

    var isLeading: Bool {
        self == .topLeading || self == .bottomLeading
    }
}

/// Where the small video stands in each corner of `area`, kept `insets` off its edges, and which corner a throw ends
/// in.
struct CallTileLayout: Equatable {
    let area: CGSize
    let insets: EdgeInsets
    let tile: CGSize

    func origin(_ corner: CallTileCorner) -> CGPoint {
        let right = area.width - insets.trailing - tile.width
        let bottom = area.height - insets.bottom - tile.height
        return CGPoint(
            x: corner.isLeading ? insets.leading : max(insets.leading, right),
            y: corner.isTop ? insets.top : max(insets.top, bottom)
        )
    }

    /// where a throw stops, as a scroll view's deceleration (0.99 a millisecond) would carry it
    static func projected(_ position: CGFloat, velocity: CGFloat) -> CGFloat {
        position - velocity / (1000 * log(0.99))
    }

    /// the corner nearest to where the tile, let go at `origin` with `velocity` (points a second), would stop
    func corner(releasedAt origin: CGPoint, velocity: CGSize) -> CallTileCorner {
        let end = CGPoint(
            x: Self.projected(origin.x, velocity: velocity.width),
            y: Self.projected(origin.y, velocity: velocity.height)
        )
        let distances = CallTileCorner.allCases.map { corner in
            let point = self.origin(corner)
            return (corner, hypot(point.x - end.x, point.y - end.y))
        }
        return distances.min { $0.1 < $1.1 }?.0 ?? .topTrailing
    }

    /// the finger's speed along the way left to go, as a fraction of that way a second: what a spring starts from
    static func springVelocity(_ velocity: CGSize, toward distance: CGSize) -> Double {
        let squared = distance.width * distance.width + distance.height * distance.height
        guard squared >= 1 else { return 0 }
        return (velocity.width * distance.width + velocity.height * distance.height) / squared
    }
}

/// The small video over the large one: it follows the finger and, let go, springs to the nearest corner the throw
/// points at; a tap swaps the two videos. Only its offset moves (a render transform): the video inside stays the same
/// view, and only this view is drawn again while it is dragged. A touch that moves less than a sloppy tap does is a tap.
struct CallVideoTile<Content: View>: View {
    /// the room the corners keep clear: the safe area, the header and the buttons while they show
    let insets: EdgeInsets
    /// held above the tile, which comes and goes with our camera
    @Binding var corner: CallTileCorner
    let swap: () -> Void
    @ViewBuilder let content: Content

    @State private var area: CGSize = .zero
    @State private var drag: CGSize = .zero
    @GestureState private var dragging = false

    var body: some View {
        let layout = CallTileLayout(area: area, insets: insets, tile: CallMetrics.pictureInPicture)
        let origin = layout.origin(corner)
        Color.clear
            .onGeometryChange(for: CGSize.self) { $0.size } action: { area = $0 }
            .overlay(alignment: .topLeading) {
                if area != .zero {
                    tile
                        .offset(x: origin.x + drag.width, y: origin.y + drag.height)
                        .gesture(
                            DragGesture(minimumDistance: SharedStyle.Space.x12)
                                .updating($dragging) { _, state, _ in state = true }
                                .onChanged { drag = $0.translation }
                                .onEnded { value in
                                    let released = CGPoint(x: origin.x + value.translation.width, y: origin.y + value.translation.height)
                                    let target = layout.corner(releasedAt: released, velocity: value.velocity)
                                    let end = layout.origin(target)
                                    let way = CGSize(width: end.x - released.x, height: end.y - released.y)
                                    withAnimation(SharedStyle.Motion.thrown(velocity: CallTileLayout.springVelocity(value.velocity, toward: way))) {
                                        corner = target
                                        drag = .zero
                                    }
                                }
                        )
                        .onChange(of: dragging) { _, dragging in
                            // a drag the system takes away ends without onEnded
                            guard !dragging, drag != .zero else { return }
                            withAnimation(SharedStyle.Motion.bar) { drag = .zero }
                        }
                        .onTapGesture(perform: swap)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(String(localized: "Call.video.swap", defaultValue: "Swap the videos"))
                        .accessibilityAddTraits(.isButton)
                        .accessibilityAction(.default, swap)
                }
            }
    }

    /// the shadow is a still shape's behind the video, not the video's own: that one would be worked out again
    /// with every frame
    private var tile: some View {
        content
            .frame(width: CallMetrics.pictureInPicture.width, height: CallMetrics.pictureInPicture.height)
            .background(SharedStyle.Colors.Shape.black.opacity(0.65))
            .clipShape(RoundedRectangle(cornerRadius: SharedStyle.Radius.field, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: SharedStyle.Radius.field, style: .continuous)
                    .stroke(SharedStyle.Colors.Shape.white.opacity(0.18), lineWidth: SharedStyle.Size.hairline)
            }
            .background {
                RoundedRectangle(cornerRadius: SharedStyle.Radius.field, style: .continuous)
                    .fill(SharedStyle.Colors.Shape.black)
                    .shadow(color: SharedStyle.Colors.Shape.black.opacity(0.4), radius: SharedStyle.Space.x16, y: SharedStyle.Space.x8)
            }
            .contentShape(RoundedRectangle(cornerRadius: SharedStyle.Radius.field, style: .continuous))
    }
}
