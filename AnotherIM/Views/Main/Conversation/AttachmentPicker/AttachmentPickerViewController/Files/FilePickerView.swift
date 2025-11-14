import SwiftUI

struct FilePickerView: View {
    @Environment(\.router) var router

    var currentDialogId: String
    let isChatSecure: Bool

    var currentUserJid: String?
    var maxAttachmentSizeBytes: Int?

    var exportService: AssetExportService
    var fileManager: AnotherFileManager?

    var body: some View {
        Form {
            Group {
                Section {
                    SharedSettingsRow(
                        iconName: "document.badge.plus",
                        title: L10n.FilePicker.selectFromFiles
                    ) {
                        guard let currentUserJid, let fileManager else { return }
                        router.showScreen(.fullScreenCover) { _ in
                            FilePickerContainer(
                                currentDialogId: currentDialogId,
                                fileManager: fileManager,
                                currentUserJid: currentUserJid,
                                isEncrypted: isChatSecure,
                                maxSizeBytes: maxAttachmentSizeBytes
                            ) {
                                router.dismissScreen()
                            }
                        }
                    }
                }
            }
        }
    }
}
