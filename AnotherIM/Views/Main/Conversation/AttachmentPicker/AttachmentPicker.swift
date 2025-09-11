import SwiftUI

/// SwiftUI representation of the picker
struct AttachmentPickerSheet: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> AttachmentPickerViewController {
        let controller = AttachmentPickerViewController()
        
        return controller
    }

    func updateUIViewController(_ uiViewController: AttachmentPickerViewController, context: Context) {}
}
