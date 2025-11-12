import SwiftUI
import Photos
import another_xmpp_swift

struct AttachmentPickerSheet: View {
    @Environment(\.router) var router

    let isChatSecure: Bool

    @State private var currentUserJid: String?
    @State private var maxAttachmentSizeBytes: Int?

    @State private var exportService = AssetExportService()
    @State private var fileManager = AnotherFileManager()

    @State private var assetCollections: [PHAssetCollection] = []
    @State private var selectedCollection: PHAssetCollection?

    @State private var photoAuthorizationStatus: PHAuthorizationStatus = PHPhotoLibrary.authorizationStatus(for: .readWrite)

    var body: some View {
        VStack {
            AttachmentPickerTabScreen { tab in
                switch tab {
                case .media:
                    VStack(alignment: .leading, spacing: UIConstants.defaultSpacing) {
                        if photoAuthorizationStatus == .limited {
                            MediaAccessView()
                        }

                        switch photoAuthorizationStatus {
                        case .authorized, .limited:
                            if let currentUserJid, let fileManager {
                                MediaLibraryPickerContainer(
                                    selectedCollection: $selectedCollection,
                                    exportService: exportService,
                                    fileManager: fileManager,
                                    isEncrypted: isChatSecure,
                                    currentUserJid: currentUserJid,
                                    maxSizeBytes: maxAttachmentSizeBytes
                                ) { attachmentURLType in
                                    print(attachmentURLType)
                                    router.dismissScreen()
                                }
                            }

                        case .notDetermined:
                            ProgressView()
                                .task {
                                    await requestPhotoAccess()
                                }

                        default:
                            EmptyView()
                        }
                    }

                case .file:
                    EmptyView()
                }
            }
        }
        .navigationBarBackButtonHidden()
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Button {
                    router.dismissScreen()
                } label: {
                    Image(systemName: "xmark")
                        .foregroundStyle(Color.Material.Elements.active)
                        .font(.title2semibold)
                }
            }

            ToolbarItem(placement: .principal) {
                SharedMenuPicker(
                    options: assetCollections,
                    selection: $selectedCollection,
                    title: { $0?.localizedTitle ?? "Album" }
                )
            }
        }
        .toolbarBackground(.hidden, for: .navigationBar)
        .task {
            loadCollections()

            for await state in await appStore.stateStream() {
                currentUserJid = state.accounts.list.filter { $0.isSelected }.first?.bareJidStr
                maxAttachmentSizeBytes = state.accounts.maxAttachmentSizeBytes
            }
        }
        .task {
            for await container in exportService.containers {
                await appStore.send(.conversation(.sendAttachment(container)))
            }
        }
        .task {
            for await _ in exportService.errors {
                showAttachmentErrorAlert()
            }
        }
    }

    private func requestPhotoAccess() async {
        photoAuthorizationStatus = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
    }

    private func loadCollections() {
        let smartAlbums = PHAssetCollection.fetchAssetCollections(with: .smartAlbum, subtype: .smartAlbumUserLibrary, options: nil)
        let userAlbums = PHAssetCollection.fetchAssetCollections(with: .album, subtype: .albumRegular, options: nil)

        var collections: [PHAssetCollection] = []
        [smartAlbums, userAlbums].forEach { fetchResult in
            fetchResult.enumerateObjects { collection, _, _ in
                let assets = PHAsset.fetchAssets(in: collection, options: nil)
                if assets.firstObject != nil {
                    collections.append(collection)
                }
            }
        }

        assetCollections = collections
        selectedCollection = assetCollections.first
    }

    private func showAttachmentErrorAlert() {
        router.showAlert(
            .alert,
            title: L10n.Conversation.Attachment.errorTitle,
            subtitle: L10n.Conversation.Attachment.errorMessage,
            alert: {
                Button(
                    role: .cancel,
                    action: {},
                    label: {
                        Text(L10n.Global.cancel)
                    }
                )
            }
        )
    }
}

private struct MediaAccessView: View {
    @Environment(\.router) var router
    
    var body: some View {
        HStack(spacing: UIConstants.defaultSpacing) {
            Text(L10n.MediaPicker.Access.limited)
                .font(.body2semibold)
                .foregroundStyle(Color.Material.Text.main)
                .multilineTextAlignment(.leading)

            Spacer()

            Button {
                router.showAlert(
                    .confirmationDialog,
                    title: L10n.Global.choose
                ) {
                    Button(L10n.MediaPicker.ManageSheet.selectMorePhotos) {
                        router.showScreen(.push) { _ in
                            LimitedPicker()
                        }
                    }

                    Button(L10n.MediaPicker.ManageSheet.changeSettings) {
                        guard let url = URL(string: UIApplication.openSettingsURLString), UIApplication.shared.canOpenURL(url) else { return }
                        UIApplication.shared.open(url, options: [:], completionHandler: nil)
                    }
                }
            } label: {
                Text(L10n.Global.Action.manage)
            }
            .buttonStyle(MicroButtonStyle())
        }
        .padding(UIConstants.defaultPadding)
    }
}

private struct LimitedPicker: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> UIViewController {
        UIViewController()
    }

    func updateUIViewController(_ uiViewController: UIViewController, context: Context) {
        PHPhotoLibrary.shared().presentLimitedLibraryPicker(from: uiViewController)
    }
}
