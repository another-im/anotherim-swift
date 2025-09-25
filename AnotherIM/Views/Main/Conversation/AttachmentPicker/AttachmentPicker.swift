import SwiftUI

/// SwiftUI representation of the picker
struct AttachmentPickerSheet: UIViewControllerRepresentable {
    private let exportService: AssetExportService
    
    private let conversationId: String
    private let currentUserJid: String
    private let onCaptureFinished: (AttachmentURLType) -> Void
    
    init(
        exportService: AssetExportService,
        conversationId: String,
        currentUserJid: String,
        onCaptureFinished: @escaping (AttachmentURLType) -> Void
    ) {
        self.conversationId = conversationId
        self.currentUserJid = currentUserJid
        self.exportService = exportService
        self.onCaptureFinished = onCaptureFinished
    }
    
    func makeUIViewController(context: Context) -> AttachmentPickerViewController {
        let controller = AttachmentPickerViewController(
            conversationId: conversationId,
            currentUserJid: currentUserJid,
            exportService: exportService,
            onCaptureFinished: onCaptureFinished
        )
        
        return controller
    }

    func updateUIViewController(_ uiViewController: AttachmentPickerViewController, context: Context) {}
}
