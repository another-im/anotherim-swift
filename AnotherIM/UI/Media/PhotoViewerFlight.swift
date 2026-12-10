import SwiftUI

/// the own photo viewer opened from a bubble
struct ChatPhotoViewerRequest: Identifiable {
    let source: PhotoViewerSource
    let openedID: String
    let load: PhotoViewerLoader
    var showInChat: (@MainActor (Int64) -> Void)?
    /// the bubble the picture grows from and goes back into; nil opens the viewer as a page
    var origin: PhotoViewerOrigin?

    var id: String { openedID }
}

/// The bubble a picture grows from into the viewer and goes back into (style guide 4в11): where it is on screen,
/// its corners and its picture; it is hidden while the viewer shows that picture.
struct PhotoViewerOrigin {
    let place: PhotoViewerOriginFrame
    let corners: ChatMediaCorners
    let image: UIImage?
    let setHidden: @MainActor (Bool) -> Void

    /// where the bubble is now; empty once its row is gone from the screen
    @MainActor var frame: CGRect {
        place.rect
    }
}

/// Where a bubble's picture is in the window, read from a view laid under it when asked: a list cell is a hosting
/// view of its own, where SwiftUI's global space is the cell's, not the window's.
@MainActor
final class PhotoViewerOriginFrame {
    fileprivate weak var view: UIView?

    var rect: CGRect {
        guard let view, view.window != nil else { return .zero }
        return view.convert(view.bounds, to: nil)
    }
}

/// laid under a bubble's picture, for its place in the window
struct PhotoViewerOriginProbe: UIViewRepresentable {
    let frame: PhotoViewerOriginFrame

    func makeUIView(context _: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        frame.view = view
        return view
    }

    func updateUIView(_ view: UIView, context _: Context) {
        frame.view = view
    }
}

/// The picture on its way between the bubble and the viewer, in the window's space.
struct PhotoViewerFlight {
    var image: UIImage
    var frame: CGRect
    var corners: ChatMediaCorners

    /// 0.3 s on a spring of 0.9
    static let motion = Animation.spring(response: 0.3, dampingFraction: 0.9)

    /// a picture of `size` in the middle of `room`
    static func rest(_ size: CGSize, in room: CGRect) -> CGRect {
        CGRect(x: room.midX - size.width / 2, y: room.midY - size.height / 2, width: size.width, height: size.height)
    }

    /// the bubble's picture fitted into `room`, for a picture the viewer has not read yet
    static func fitted(_ image: UIImage, in room: CGRect) -> CGRect {
        guard image.size.width > 0, image.size.height > 0 else { return rest(.zero, in: room) }
        let scale = min(room.width / image.size.width, room.height / image.size.height)
        return rest(CGSize(width: image.size.width * scale, height: image.size.height * scale), in: room)
    }
}

struct PhotoViewerFlightView: View {
    let flight: PhotoViewerFlight

    var body: some View {
        GeometryReader { geometry in
            let place = geometry.frame(in: .global).origin
            Image(uiImage: flight.image)
                .resizable()
                .scaledToFill()
                .frame(width: flight.frame.width, height: flight.frame.height)
                .clipShape(flight.corners.shape)
                .position(x: flight.frame.midX - place.x, y: flight.frame.midY - place.y)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

extension View {
    /// a cover that comes and goes without the system's slide: the viewer draws its own way in and out
    func photoViewerCover(item: Binding<ChatPhotoViewerRequest?>, onDismiss: (() -> Void)? = nil, content: @escaping (ChatPhotoViewerRequest) -> some View) -> some View {
        fullScreenCover(item: item, onDismiss: onDismiss) { request in
            if request.origin != nil {
                content(request)
                    .presentationBackground(.clear)
            } else {
                content(request)
            }
        }
    }
}

extension Binding where Value == ChatPhotoViewerRequest? {
    /// set without the cover's slide when the viewer has a bubble to grow from or go back into
    @MainActor
    func setQuietly(_ request: ChatPhotoViewerRequest?) {
        var transaction = Transaction()
        transaction.disablesAnimations = (request ?? wrappedValue)?.origin != nil
        withTransaction(transaction) { wrappedValue = request }
    }
}
