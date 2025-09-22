import SwiftUI

/// SwiftUI representation of the picker
struct AttachmentPickerSheet: UIViewControllerRepresentable {
    private let conversationId: String
    private let currentUserJid: String
    private let onCaptureFinished: (AttachmentURLType) -> Void
    
    init(
        conversationId: String,
        currentUserJid: String,
        onCaptureFinished: @escaping (AttachmentURLType) -> Void
    ) {
        self.conversationId = conversationId
        self.currentUserJid = currentUserJid
        self.onCaptureFinished = onCaptureFinished
    }
    
    func makeUIViewController(context: Context) -> AttachmentPickerViewController {
        let controller = AttachmentPickerViewController(
            conversationId: conversationId,
            currentUserJid: currentUserJid,
            onCaptureFinished: onCaptureFinished
        )
        
        return controller
    }

    func updateUIViewController(_ uiViewController: AttachmentPickerViewController, context: Context) {}
}
