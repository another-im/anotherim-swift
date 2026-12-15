import SwiftUI
import UIKit

/// A pinch's zoom of the large video: the scale follows the pinch from 1 up to `maxScale`, the point under the fingers
/// stays under them as they move, and the picture never uncovers the screen's edge. The video fills its frame
/// (aspect fill), so the pan is clamped by the frame alone.
struct CallZoom: Equatable {
    static let maxScale: CGFloat = 10

    var scale: CGFloat = 1
    /// how far the video's centre moved from the frame's
    var offset: CGSize = .zero

    init() {}

    /// - Parameters:
    ///   - gestureScale: the pinch's scale
    ///   - pinchLocation: where the pinch began, in the frame
    ///   - translation: how far the fingers moved since (`CallPinch`)
    init(gestureScale: CGFloat, pinchLocation: CGPoint, translation: CGSize, size: CGSize) {
        let scale = max(1, min(Self.maxScale, gestureScale))
        let pinchOffset = CGSize(width: pinchLocation.x - size.width / 2, height: pinchLocation.y - size.height / 2)
        let limit = CGSize(width: size.width * (scale - 1) / 2, height: size.height * (scale - 1) / 2)
        self.scale = scale
        offset = CGSize(
            width: max(-limit.width, min(limit.width, translation.width - pinchOffset.width * (scale - 1))),
            height: max(-limit.height, min(limit.height, translation.height - pinchOffset.height * (scale - 1)))
        )
    }
}

/// Where a pinch began and how far its fingers moved since. Their centre jumps when a finger lifts or comes down
/// again; the translation does not.
struct CallPinch: Equatable {
    let location: CGPoint
    private(set) var translation: CGSize = .zero
    private var start: CGPoint
    private var touches: Int

    init(location: CGPoint, touches: Int) {
        self.location = location
        start = location
        self.touches = touches
    }

    mutating func update(location: CGPoint, touches: Int) {
        if touches != self.touches {
            self.touches = touches
            start = CGPoint(x: location.x - translation.width, y: location.y - translation.height)
        }
        translation = CGSize(width: location.x - start.x, height: location.y - start.y)
    }
}

/// The large video, zoomed by a pinch and sprung back to 1x once the fingers lift. Only its scale and offset change
/// (render transforms) and only this view is drawn again while the fingers move; a tap still goes to the screen.
struct CallZoomableVideo<Content: View>: View {
    let isEnabled: Bool
    @ViewBuilder let content: Content

    @State private var size: CGSize = .zero
    @State private var pinch: CallPinch?
    @State private var zoom = CallZoom()

    var body: some View {
        Color.clear
            .overlay {
                content
                    .scaleEffect(zoom.scale)
                    .offset(zoom.offset)
            }
            .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
            .contentShape(Rectangle())
            .gesture(CallPinchGesture(isEnabled: isEnabled, changed: changed, ended: ended))
    }

    private func changed(scale: CGFloat, location: CGPoint, touches: Int) {
        if pinch == nil {
            pinch = CallPinch(location: location, touches: touches)
        }
        pinch?.update(location: location, touches: touches)
        guard let pinch else { return }
        zoom = CallZoom(gestureScale: scale, pinchLocation: pinch.location, translation: pinch.translation, size: size)
    }

    private func ended() {
        pinch = nil
        withAnimation(SharedStyle.Motion.bar) { zoom = CallZoom() }
    }
}

/// The system's pinch, for where its fingers are and how many: a SwiftUI magnification gives neither.
private struct CallPinchGesture: UIGestureRecognizerRepresentable {
    let isEnabled: Bool
    let changed: (CGFloat, CGPoint, Int) -> Void
    let ended: () -> Void

    func makeUIGestureRecognizer(context _: Context) -> UIPinchGestureRecognizer {
        UIPinchGestureRecognizer()
    }

    func updateUIGestureRecognizer(_ recognizer: UIPinchGestureRecognizer, context _: Context) {
        recognizer.isEnabled = isEnabled
    }

    func handleUIGestureRecognizerAction(_ recognizer: UIPinchGestureRecognizer, context: Context) {
        switch recognizer.state {
        case .began, .changed:
            guard recognizer.numberOfTouches > 0 else { return }
            changed(recognizer.scale, context.converter.localLocation, recognizer.numberOfTouches)

        case .ended, .cancelled, .failed:
            ended()

        default:
            break
        }
    }
}
