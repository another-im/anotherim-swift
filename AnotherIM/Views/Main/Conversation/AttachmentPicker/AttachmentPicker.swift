import SwiftUI

/// SwiftUI representation of the picker
struct AttachmentPickerSheet: UIViewControllerRepresentable {
    private let exportService: AssetExportService
    private let fileManager: AnotherFileManager
    
    private let isEncrypted: Bool
    
    private let currentUserJid: String
    
    private let maxSizeBytes: Int?
    
    private let onCaptureFinished: ([FileContainerWrapper]) -> Void
    
    init(
        exportService: AssetExportService,
        fileManager: AnotherFileManager,
        isEncrypted: Bool,
        currentUserJid: String,
        maxSizeBytes: Int?,
        onCaptureFinished: @escaping ([FileContainerWrapper]) -> Void
    ) {
        self.exportService = exportService
        self.fileManager = fileManager
        self.isEncrypted = isEncrypted
        self.currentUserJid = currentUserJid
        self.maxSizeBytes = maxSizeBytes

        self.onCaptureFinished = onCaptureFinished
    }
    
    func makeUIViewController(context: Context) -> AttachmentPickerViewController {
        let controller = AttachmentPickerViewController(
            exportService: exportService,
            fileManager: fileManager,
            currentUserJid: currentUserJid,
            isEncrypted: isEncrypted,
            maxSizeBytes: maxSizeBytes,
            onCaptureFinished: onCaptureFinished
        )
        
        return controller
    }

    func updateUIViewController(_ uiViewController: AttachmentPickerViewController, context: Context) {}
}
