import SwiftUI
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

// The package's one place for UIKit and AppKit: pictures from bytes and
// files, the clipboard, the camera, an input method's marked text, the
// swipe to reply.

enum Platform {
    static func image(_ data: Data) -> Image? {
        Image(data: data)
    }

    static func copy(_ text: String) {
        #if canImport(UIKit)
        UIPasteboard.general.string = text
        #else
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #endif
    }

    #if os(iOS)
    @MainActor static var hasCamera: Bool { UIImagePickerController.isSourceTypeAvailable(.camera) }
    #else
    static let hasCamera = false
    #endif

    /// An input method is composing in the focused field (marked text): its
    /// Return is the input method's, not Send.
    #if os(macOS)
    @MainActor static var isComposingText: Bool {
        (NSApp.keyWindow?.firstResponder as? NSTextView)?.hasMarkedText() ?? false
    }
    #else
    static let isComposingText = false
    #endif
}

#if os(iOS)
/// A pan that begins only for a drag to the right, so the transcript's
/// vertical scrolling never waits on it: a SwiftUI `DragGesture` on a row
/// took the scroll from the list (iOS 18 and later).
///
/// It sits on the bubble alone, so a drag from the transcript's empty side
/// is the system's back swipe (iOS 26 takes it from anywhere in the
/// content). Back wins at the screen's edge: the reply waits for the edge
/// swipe to fail and does not begin in the edge's first 24 points; on the
/// bubble the reply goes first and iOS 26's content back swipe waits for it.
struct ReplyPan: UIGestureRecognizerRepresentable {
    let onChange: (CGFloat) -> Void
    let onEnd: () -> Void

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.delegate = context.coordinator
        return pan
    }

    func handleUIGestureRecognizerAction(_ recognizer: UIPanGestureRecognizer, context _: Context) {
        switch recognizer.state {
        case .changed: onChange(max(0, recognizer.translation(in: recognizer.view).x))
        case .ended, .cancelled, .failed: onEnd()
        default: break
        }
    }

    func makeCoordinator(converter _: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let pan = recognizer as? UIPanGestureRecognizer else { return false }
            let velocity = pan.velocity(in: pan.view)
            let start = pan.location(in: nil).x - pan.translation(in: nil).x
            return start > 24 && velocity.x > 0 && abs(velocity.x) > abs(velocity.y) * 2
        }

        func gestureRecognizer(_: UIGestureRecognizer, shouldRequireFailureOf other: UIGestureRecognizer) -> Bool {
            other is UIScreenEdgePanGestureRecognizer
        }

        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            guard #available(iOS 26, *) else { return false }
            let navigation = sequence(first: recognizer.view as UIResponder?) { $0?.next }.lazy.compactMap { $0 as? UINavigationController }.first
            return navigation?.interactiveContentPopGestureRecognizer === other
        }
    }
}

/// The system camera, for a photo or a video to send: hands back the file.
struct CameraPicker: UIViewControllerRepresentable {
    let onDone: (URL?) -> Void

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.mediaTypes = ["public.image", "public.movie"]
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_: UIImagePickerController, context _: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(onDone: onDone) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let onDone: (URL?) -> Void

        init(onDone: @escaping (URL?) -> Void) {
            self.onDone = onDone
        }

        func imagePickerController(_: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            var file = info[.mediaURL] as? URL
            if file == nil, let image = info[.originalImage] as? UIImage, let data = image.jpegData(compressionQuality: 0.85) {
                let url = FileManager.default.temporaryDirectory.appendingPathComponent("photo-\(UUID().uuidString).jpg")
                if (try? data.write(to: url)) != nil { file = url }
            }
            onDone(file)
        }

        func imagePickerControllerDidCancel(_: UIImagePickerController) {
            onDone(nil)
        }
    }
}
#endif
