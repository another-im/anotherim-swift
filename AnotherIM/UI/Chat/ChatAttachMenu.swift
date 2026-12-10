import AVFoundation
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// The paperclip's menu (style guide 4в7): on the phone and the iPad the photo library first, the camera, then a
/// file; on the Mac a file from the disk first. An item that asks for more before it acts ends with an ellipsis;
/// File… is gone where the settings turn files off, Camera… where the device has none. What is picked or taken
/// goes to the tray over the field.
struct ChatAttachMenu<Face: View>: View {
    let allowsFiles: Bool
    let remaining: Int
    let onPick: @MainActor ([PickedAttachment]) -> Void
    let onError: @MainActor (any Error) -> Void
    @ViewBuilder let face: () -> Face

    @State private var showsFiles = false
    @State private var showsLibrary = false
    @State private var showsCamera = false
    @State private var showsCameraOff = false
    @State private var libraryPicked: [PickedAttachment] = []

    var body: some View {
        KitMenuButton(entries: { entries }, label: face)
        .fileImporter(isPresented: $showsFiles, allowedContentTypes: [.item], allowsMultipleSelection: remaining > 1, onCompletion: filesPicked)
        .sheet(isPresented: $showsLibrary, onDismiss: libraryClosed) {
            ChatPhotoLibrary(limit: max(1, remaining), onPick: { libraryPicked = $0 }, onError: onError)
                .presentationDetents([.fraction(2.0 / 3.0), .large])
                .presentationDragIndicator(.visible)
        }
        .fullScreenCover(isPresented: SharedStyle.isMac ? .constant(false) : $showsCamera) {
            ChatSystemCamera(onCapture: cameraCaptured, onCancel: { showsCamera = false }, onError: cameraFailed)
                .ignoresSafeArea()
        }
        // the mac has no system camera: ours, in a sheet
        .sheet(isPresented: SharedStyle.isMac ? $showsCamera : .constant(false)) {
            ChatMacCamera(onCapture: cameraCaptured, onCancel: { showsCamera = false }, onError: cameraFailed)
                .presentationSizing(SharedModalSize(width: 720, height: 560))
        }
        .alert(String(localized: "Chat.Attachments.cameraOff", defaultValue: "Camera access is off"), isPresented: $showsCameraOff) {
            Button(String(localized: "DeviceLinkScan.camera.settings", defaultValue: "Open Settings")) {
                if let url = UIApplication.settingsURL(pane: .camera) { UIApplication.shared.open(url) }
            }
            Button(String(localized: .globalCancel), role: .cancel) {}
        }
    }

    private var entries: [KitMenuEntry] {
        SharedStyle.isMac ? fileItem + libraryItem + cameraItem : libraryItem + cameraItem + fileItem
    }

    private var fileItem: [KitMenuEntry] {
        guard allowsFiles else { return [] }
        return [.item(KitMenuItem(id: "file", title: String(localized: "Chat.Attachments.menu.file", defaultValue: "File…"), systemImage: "doc") { showsFiles = true })]
    }

    private var libraryItem: [KitMenuEntry] {
        [.item(KitMenuItem(id: "library", title: String(localized: "Chat.Attachments.library", defaultValue: "Photo or Video…"), systemImage: "photo.on.rectangle") {
            libraryPicked = []
            showsLibrary = true
        })]
    }

    private var cameraItem: [KitMenuEntry] {
        // the mac's camera screen is ours and says when there is none (continuity may bring one)
        guard SharedStyle.isMac || UIImagePickerController.isSourceTypeAvailable(.camera) else { return [] }
        return [.item(KitMenuItem(id: "camera", title: String(localized: "Chat.Attachments.camera", defaultValue: "Camera…"), systemImage: "camera", action: openCamera))]
    }

    private func openCamera() {
        Task { @MainActor in
            var status = AVCaptureDevice.authorizationStatus(for: .video)
            if status == .notDetermined {
                _ = await AVCaptureDevice.requestAccess(for: .video)
                status = AVCaptureDevice.authorizationStatus(for: .video)
            }
            if status == .authorized { showsCamera = true } else { showsCameraOff = true }
        }
    }

    private func cameraFailed(_ error: any Error) {
        onError(error)
        showsCamera = false
    }

    private func cameraCaptured(_ url: URL) {
        showsCamera = false
        do {
            onPick([try PickedAttachment.file(url, temporary: true)])
        } catch {
            try? FileManager.default.removeItem(at: url)
            onError(error)
        }
    }

    /// once the sheet is down, so the tray does not grow under it
    private func libraryClosed() {
        let picked = libraryPicked
        libraryPicked = []
        if !picked.isEmpty { onPick(picked) }
    }

    /// copied at once: the picker's addresses are security-scoped and short-lived
    private func filesPicked(_ result: Result<[URL], any Error>) {
        switch result {
        case .success(let urls):
            var picked: [PickedAttachment] = []
            do {
                for url in urls.prefix(max(1, remaining)) {
                    picked.append(try ChatFileImport.copy(url))
                }
            } catch {
                for item in picked {
                    if let url = item.fileURL { try? FileManager.default.removeItem(at: url) }
                }
                onError(error)
                return
            }
            onPick(picked)

        case .failure(let error):
            onError(error)
        }
    }
}

enum ChatFileImport {
    static func copy(_ url: URL) throws -> PickedAttachment {
        let accessing = url.startAccessingSecurityScopedResource()
        defer {
            if accessing { url.stopAccessingSecurityScopedResource() }
        }
        let fileExtension = url.pathExtension
        let copyURL = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString.lowercased(), isDirectory: false)
            .appendingPathExtension(fileExtension.isEmpty ? "bin" : fileExtension)
        var coordinatorError: NSError?
        var copyError: (any Error)?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordinatorError) { readURL in
            do {
                try FileManager.default.copyItem(at: readURL, to: copyURL)
            } catch {
                copyError = error
            }
        }
        if let coordinatorError { throw coordinatorError }
        if let copyError { throw copyError }
        let declared = UTType(filenameExtension: fileExtension)?.preferredMIMEType
        return try PickedAttachment.file(copyURL, name: url.lastPathComponent, declaredMIME: declared, temporary: true)
    }
}

/// The system camera, photo and video.
struct ChatSystemCamera: UIViewControllerRepresentable {
    let onCapture: @MainActor (URL) -> Void
    let onCancel: @MainActor () -> Void
    let onError: @MainActor (any Error) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        if UIImagePickerController.isCameraDeviceAvailable(.rear) {
            picker.cameraDevice = .rear
        }
        let available = Set(UIImagePickerController.availableMediaTypes(for: .camera) ?? [])
        let wanted = [UTType.image.identifier, UTType.movie.identifier].filter(available.contains)
        if !wanted.isEmpty { picker.mediaTypes = wanted }
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_: UIImagePickerController, context _: Context) {}

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        private let parent: ChatSystemCamera

        init(parent: ChatSystemCamera) {
            self.parent = parent
        }

        func imagePickerControllerDidCancel(_: UIImagePickerController) {
            parent.onCancel()
        }

        func imagePickerController(_: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            do {
                let url: URL
                if info[.mediaType] as? String == UTType.movie.identifier, let source = info[.mediaURL] as? URL {
                    url = Self.temporaryURL(source.pathExtension.isEmpty ? "mov" : source.pathExtension)
                    try FileManager.default.copyItem(at: source, to: url)
                } else {
                    guard let image = info[.originalImage] as? UIImage, let data = image.jpegData(compressionQuality: 0.9) else {
                        throw CocoaError(.fileReadUnknown)
                    }
                    url = Self.temporaryURL("jpg")
                    try data.write(to: url, options: .atomic)
                }
                parent.onCapture(url)
            } catch {
                parent.onError(error)
            }
        }

        private static func temporaryURL(_ fileExtension: String) -> URL {
            FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString.lowercased()).appendingPathExtension(fileExtension)
        }
    }
}
