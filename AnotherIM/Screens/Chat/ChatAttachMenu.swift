import AVFoundation
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// the paperclip's menu: a file, the photo library, the camera. on the mac a file from the disk comes first
struct ChatAttachMenu<Label: View>: View {
    /// settings' access from files
    let allowsFiles: Bool
    let remaining: Int
    let onPick: @MainActor ([PickedAttachment]) -> Void
    let onError: @MainActor (any Error) -> Void
    @ViewBuilder let label: () -> Label

    @State private var showsFiles = false
    @State private var showsLibrary = false
    @State private var showsCamera = false
    @State private var showsCameraDenied = false
    @State private var libraryPicked: [PickedAttachment] = []

    var body: some View {
        Menu {
            if Self.isMac {
                fileItem
                libraryItem
                cameraItem
            } else {
                libraryItem
                cameraItem
                fileItem
            }
        } label: {
            label()
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .menuOrder(.fixed)
        .fileImporter(
            isPresented: $showsFiles,
            allowedContentTypes: [.item],
            allowsMultipleSelection: remaining > 1,
            onCompletion: filesPicked
        )
        .sheet(isPresented: $showsLibrary, onDismiss: libraryClosed) {
            ChatAttachmentPicker(
                selection: $libraryPicked,
                selectionLimit: max(1, remaining),
                // the field is the caption, as in anotherim-js
                allowsCaption: false,
                onError: onError
            )
            .presentationDetents([.fraction(2.0 / 3.0), .large])
            .presentationDragIndicator(.visible)
            .presentationSizing(SharedModalSize.list)
        }
        .modifier(CameraPresentation(isPresented: $showsCamera, onCapture: cameraCaptured, onError: onError))
        .alert(
            String(localized: "Chat.Attachments.cameraOff", defaultValue: "Camera access is off"),
            isPresented: $showsCameraDenied
        ) {
            Button(String(localized: "DeviceLinkScan.camera.settings", defaultValue: "Open Settings")) {
                if let url = UIApplication.settingsURL(pane: .camera) {
                    UIApplication.shared.open(url)
                }
            }
            Button(String(localized: .globalCancel), role: .cancel) {}
        }
    }
}

private extension ChatAttachMenu {
    static var isMac: Bool {
        UIDevice.current.userInterfaceIdiom == .mac
    }

    /// the mac's camera screen is ours and says when there is none (continuity may bring one)
    static var hasCamera: Bool {
        isMac || UIImagePickerController.isSourceTypeAvailable(.camera)
    }

    @ViewBuilder
    var fileItem: some View {
        if allowsFiles {
            Button {
                showsFiles = true
            } label: {
                SwiftUI.Label(String(localized: "Chat.Attachments.menu.file", defaultValue: "File…"), systemImage: "doc")
            }
        }
    }

    var libraryItem: some View {
        Button {
            libraryPicked = []
            showsLibrary = true
        } label: {
            SwiftUI.Label(
                String(localized: "Chat.Attachments.library", defaultValue: "Photo or Video…"),
                systemImage: "photo.on.rectangle"
            )
        }
    }

    @ViewBuilder
    var cameraItem: some View {
        if Self.hasCamera {
            Button(action: openCamera) {
                SwiftUI.Label(String(localized: "Chat.Attachments.camera", defaultValue: "Camera…"), systemImage: "camera")
            }
        }
    }

    func openCamera() {
        Task { @MainActor in
            var status = AVCaptureDevice.authorizationStatus(for: .video)
            if status == .notDetermined {
                _ = await AVCaptureDevice.requestAccess(for: .video)
                status = AVCaptureDevice.authorizationStatus(for: .video)
            }
            if status == .authorized {
                showsCamera = true
            } else {
                showsCameraDenied = true
            }
        }
    }

    func cameraCaptured(_ url: URL) {
        showsCamera = false
        do {
            onPick([try PickedAttachment.file(url, temporary: true)])
        } catch {
            try? FileManager.default.removeItem(at: url)
            onError(error)
        }
    }

    /// once the sheet is down, so the tray does not grow under it
    func libraryClosed() {
        let picked = libraryPicked
        libraryPicked = []
        if !picked.isEmpty {
            onPick(picked)
        }
    }

    /// copied at once: the picker's urls are security-scoped and short-lived
    func filesPicked(_ result: Result<[URL], any Error>) {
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

/// the system camera on the phone and ipad; ours in a sheet on the mac, which has no system one
private struct CameraPresentation: ViewModifier {
    @Binding var isPresented: Bool
    let onCapture: @MainActor (URL) -> Void
    let onError: @MainActor (any Error) -> Void

    func body(content: Content) -> some View {
        if UIDevice.current.userInterfaceIdiom == .mac {
            content.sheet(isPresented: $isPresented) {
                ChatMacCamera(onCapture: onCapture, onCancel: cancel, onError: failed)
                    .presentationSizing(SharedModalSize(width: 720, height: 560))
            }
        } else {
            content.fullScreenCover(isPresented: $isPresented) {
                ChatSystemCamera(onCapture: onCapture, onCancel: cancel, onError: failed)
                    .ignoresSafeArea()
            }
        }
    }

    func cancel() {
        isPresented = false
    }

    func failed(_ error: any Error) {
        onError(error)
        isPresented = false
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
