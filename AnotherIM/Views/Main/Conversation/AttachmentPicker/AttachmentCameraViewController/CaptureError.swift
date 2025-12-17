import Foundation

enum CaptureError: LocalizedError {
    case noOutput
    case unableToCreateDirectory(underlying: Error)
    case unableToSetZoomFactor(underlying: Error)
    case unableToFlipCamera(underlying: Error)
    case noDevice
    case photoError(underlying: Error)
    case noFileDataRepresentation
    case unableToWriteData(underlying: Error)
    case unableToGetThumbnailData
    case unableToGenerateThumbnail(underlying: Error)

    var errorDescription: String? {
        switch self {
        case .noOutput, .noDevice:
            return L10n.Camera.Error.noOutput

        case .unableToCreateDirectory:
            return L10n.Camera.Error.unableToCreateDirectory

        case .unableToSetZoomFactor:
            return L10n.Camera.Error.unableToSetZoomFactor

        case .unableToFlipCamera:
            return L10n.Camera.Error.unableToFlipCamera

        case .photoError:
            return L10n.Camera.Error.Alert.photoError

        case .noFileDataRepresentation:
            return L10n.Camera.Error.Alert.noFileDataRepresentation

        case .unableToWriteData:
            return L10n.Camera.Error.Alert.unableToWriteData

        case .unableToGetThumbnailData:
            return L10n.Camera.Error.Alert.unableToGetThumbnailData

        case .unableToGenerateThumbnail:
            return L10n.Camera.Error.Alert.unableToGenerateThumbnail
        }
    }
}
