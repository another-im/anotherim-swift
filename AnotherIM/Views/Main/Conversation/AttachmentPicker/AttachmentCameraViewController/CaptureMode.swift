import Foundation

enum CaptureMode: CaseIterable {
    case video
    case photo

    var title: String {
        switch self {
        case .video:
            return L10n.Camera.CaptureMode.video

        case .photo:
            return L10n.Camera.CaptureMode.photo
        }
    }
}
