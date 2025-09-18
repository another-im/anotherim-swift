import SwiftUI

/// SwiftUI representation of the picker
struct AttachmentPickerSheet: UIViewControllerRepresentable {
    private let conversationId: String
    private let currentUserJid: String
    
    init(conversationId: String, currentUserJid: String) {
        self.conversationId = conversationId
        self.currentUserJid = currentUserJid
    }
    
    func makeUIViewController(context: Context) -> AttachmentPickerViewController {
        let controller = AttachmentPickerViewController(conversationId: conversationId, currentUserJid: currentUserJid)
        
        return controller
    }

    func updateUIViewController(_ uiViewController: AttachmentPickerViewController, context: Context) {}
}
