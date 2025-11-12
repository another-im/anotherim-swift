import SwiftUI
import Photos

struct MediaLibraryPickerContainer: UIViewControllerRepresentable {
    @Binding var selectedCollection: PHAssetCollection?

    private let exportService: AssetExportService

    private let fileManager: AnotherFileManager

    private let isEncrypted: Bool

    private let currentUserJid: String

    private let maxSizeBytes: Int?

    private let onCaptureFinished: ([FileContainerWrapper]) -> Void

    init(
        selectedCollection: Binding<PHAssetCollection?>,
        exportService: AssetExportService,
        fileManager: AnotherFileManager,
        isEncrypted: Bool,
        currentUserJid: String,
        maxSizeBytes: Int?,
        onCaptureFinished: @escaping ([FileContainerWrapper]) -> Void
    ) {
        self._selectedCollection = selectedCollection

        self.exportService = exportService
        self.fileManager = fileManager
        self.isEncrypted = isEncrypted
        self.currentUserJid = currentUserJid
        self.maxSizeBytes = maxSizeBytes

        self.onCaptureFinished = onCaptureFinished
    }

    func makeUIViewController(context: Context) -> MediaLibraryPickerViewController {
        let viewController = MediaLibraryPickerViewController(
            exportService: exportService,
            fileManager: fileManager,
            currentUserJid: currentUserJid,
            isEncrypted: isEncrypted,
            maxSizeBytes: maxSizeBytes,
            onCaptureFinished: onCaptureFinished
        )
        return viewController
    }

    func updateUIViewController(_ viewController: MediaLibraryPickerViewController, context: Context) {
        viewController.updateSelectedCollection(selectedCollection)
    }
}
