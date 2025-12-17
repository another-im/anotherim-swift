import Photos
import SwiftUI

struct MediaLibraryPickerContainer: UIViewControllerRepresentable {
    @Binding var selectedCollection: PHAssetCollection?

    @Binding private var selectedAssets: [PHAsset]

    private let fileManager: AnotherFileManager

    private let isEncrypted: Bool

    private let currentUserJid: String

    private let maxSizeBytes: Int?

    private let completion: () -> Void

    init(
        selectedCollection: Binding<PHAssetCollection?>,
        selectedAssets: Binding<[PHAsset]>,
        fileManager: AnotherFileManager,
        isEncrypted: Bool,
        currentUserJid: String,
        maxSizeBytes: Int?,
        completion: @escaping () -> Void
    ) {
        _selectedCollection = selectedCollection
        _selectedAssets = selectedAssets

        self.fileManager = fileManager
        self.isEncrypted = isEncrypted
        self.currentUserJid = currentUserJid
        self.maxSizeBytes = maxSizeBytes

        self.completion = completion
    }

    func makeUIViewController(context _: Context) -> MediaLibraryPickerViewController {
        let viewController = MediaLibraryPickerViewController(
            selectedAssets: $selectedAssets,
            fileManager: fileManager,
            currentUserJid: currentUserJid,
            isEncrypted: isEncrypted,
            maxSizeBytes: maxSizeBytes,
            completion: completion
        )
        return viewController
    }

    func updateUIViewController(_ viewController: MediaLibraryPickerViewController, context _: Context) {
        viewController.updateSelectedCollection(selectedCollection)
    }
}
