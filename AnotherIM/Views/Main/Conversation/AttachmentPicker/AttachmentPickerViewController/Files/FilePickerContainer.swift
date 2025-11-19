import another_xmpp_swift
import SwiftUI

struct FilePickerContainer: UIViewControllerRepresentable {
    typealias UIViewControllerType = UIDocumentPickerViewController

    private let currentDialogId: String
    private let fileManager: AnotherFileManager
    private let currentUserJid: String
    private let isEncrypted: Bool
    private let maxSizeBytes: Int?
    private let completion: () -> Void

    init(
        currentDialogId: String,
        fileManager: AnotherFileManager,
        currentUserJid: String,
        isEncrypted: Bool,
        maxSizeBytes: Int? = nil,
        completion: @escaping () -> Void
    ) {
        self.currentDialogId = currentDialogId
        self.fileManager = fileManager
        self.currentUserJid = currentUserJid
        self.isEncrypted = isEncrypted
        self.maxSizeBytes = maxSizeBytes
        self.completion = completion
    }

    // MARK: - Coordinator

    func makeCoordinator() -> FilePickerHandler {
        FilePickerHandler(
            currentDialogId: currentDialogId,
            fileManager: fileManager,
            currentUserJid: currentUserJid,
            isEncrypted: isEncrypted,
            maxSizeBytes: maxSizeBytes,
            completion: completion
        )
    }

    // MARK: - UIViewControllerRepresentable

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let documentPicker = UIDocumentPickerViewController(
            forOpeningContentTypes: [.item],
            asCopy: true
        )
        documentPicker.allowsMultipleSelection = true
        documentPicker.delegate = context.coordinator
        return documentPicker
    }

    func updateUIViewController(_: UIDocumentPickerViewController, context _: Context) {}
}

final class FilePickerHandler: NSObject, UIDocumentPickerDelegate {
    private let currentDialogId: String
    private let fileManager: AnotherFileManager
    private let currentUserJid: String
    private let isEncrypted: Bool
    private let maxSizeBytes: Int?
    private let completion: () -> Void

    enum FilePickerError: LocalizedError {
        case unableToSaveFile
        case fileTooLarge(maxSizeBytes: Int)

        var localizedDescription: String {
            switch self {
            case .unableToSaveFile:
                return L10n.FilePicker.Error.unableToCreateContainer

            case .fileTooLarge(let maxSizeBytes):
                return L10n.FilePicker.Error.fileTooLarge(maxSizeBytes)
            }
        }
    }

    init(
        currentDialogId: String,
        fileManager: AnotherFileManager,
        currentUserJid: String,
        isEncrypted: Bool,
        maxSizeBytes: Int?,
        completion: @escaping () -> Void
    ) {
        self.currentDialogId = currentDialogId
        self.fileManager = fileManager
        self.currentUserJid = currentUserJid
        self.isEncrypted = isEncrypted
        self.maxSizeBytes = maxSizeBytes
        self.completion = completion
    }

    // MARK: - UIDocumentPickerDelegate

    func documentPicker(
        _: UIDocumentPickerViewController,
        didPickDocumentsAt urls: [URL]
    ) {
        defer { completion() }
        Task {
            for url in urls {
                do {
                    let wrapper = try createContainerForFile(url: url, useEncryption: isEncrypted)
                    let fileName = wrapper.container.uuid

                    let directory = try await fileManager.directoryForUser(withJid: currentUserJid)
                    let destinationURL = directory.appendingPathComponent(fileName)

                    guard let data = wrapper.container.toData() else { throw AttachmentError.unableToWriteOnDisk }
                    try data.write(to: destinationURL)

                    await appStore.send(.conversation(.sendAttachment(wrapper)))
                } catch {
                    guard let pickerError = error as? FilePickerError else { continue }
                    let attachmentError: AttachmentError = switch pickerError {
                    case .fileTooLarge:
                        .fileTooLarge

                    default:
                        .unableToWriteOnDisk
                    }
                    await appStore.send(.conversation(.attachmentFailed(dialogId: currentDialogId, error: attachmentError)))
                    continue
                }
            }
        }
    }

    // MARK: - Helpers

    private func createContainerForFile(
        url: URL,
        useEncryption: Bool
    ) throws -> FileContainerWrapper {
        let data = try Data(contentsOf: url)
        let fileExtension = url.pathExtension
        var container = FileContainer(
            file: data,
            thumbnail: nil,
            filetype: fileExtension
        )

        let overheadSize = Const.overheadSizeBytes
        if let maxSizeBytes, data.count + overheadSize > maxSizeBytes {
            throw FilePickerError.fileTooLarge(maxSizeBytes: maxSizeBytes - overheadSize)
        }

        var keys: FileContainer.Keys?
        if useEncryption {
            let generatedKeys = try FileContainer.generateKeys()
            keys = generatedKeys
            try container.encrypt(with: generatedKeys)
        }

        return FileContainerWrapper(container: container, keys: keys)
    }
}
