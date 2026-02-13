import another_xmpp_swift
import Photos
import SwiftUI

struct AttachmentPickerSheet: View {
    @Environment(\.router) var router

    @State private var selectedTab: AttachmentTab = .media

    @State private var currentUserJid: String?
    @State private var currentDialogId: String = ""

    let isChatSecure: Bool

    @State var maxAttachmentSizeBytes: Int?
    @State private var attachmentError: AttachmentError?

    @State private var exportService = AssetExportService()
    @State private var fileManager = AnotherFileManager()

    @State private var assetCollections: [PHAssetCollection] = []
    @State private var selectedCollection: PHAssetCollection?
    @State private var selectedAssets: [PHAsset] = []

    @State private var photoAuthorizationStatus: PHAuthorizationStatus = PHPhotoLibrary.authorizationStatus(for: .readWrite)

    var body: some View {
        VStack {
            AttachmentPickerTabScreen(
                selectedTab: $selectedTab
            ) { tab in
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
                                    selectedAssets: $selectedAssets,
                                    fileManager: fileManager,
                                    isEncrypted: isChatSecure,
                                    currentUserJid: currentUserJid,
                                    maxSizeBytes: maxAttachmentSizeBytes
                                ) {
                                    router.dismissScreen()
                                }
                            }

                        case .notDetermined:
                            ProgressView()
                                .task {
                                    await requestPhotoAccess()
                                }

                        case .denied, .restricted:
                            MediaPermissionDeniedView()

                        @unknown default:
                            EmptyView()
                        }
                    }

                case .file:
                    FilePickerView(
                        currentDialogId: currentDialogId,
                        isChatSecure: isChatSecure,
                        currentUserJid: currentUserJid,
                        maxAttachmentSizeBytes: maxAttachmentSizeBytes,
                        fileManager: fileManager
                    )
                }
            }
            .overlay(alignment: .bottom) {
                if !selectedAssets.isEmpty {
                    MediaSendingBar {
                        Task {
                            guard
                                let fileManager,
                                let currentUserJid,
                                let url = try? await fileManager.directoryForUser(withJid: currentUserJid)
                            else { return }

                            await exportService.exportAssets(selectedAssets, to: url, useEncryption: isChatSecure, attachmentTargetSizeBytes: maxAttachmentSizeBytes)
                        }
                    }
                    .transition(.move(edge: .bottom))
                }
            }
            // TODO: consider changes for animation
//            .animation(.easeInOut, value: !selectedAssets.isEmpty)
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
                switch selectedTab {
                case .media:
                    SharedMenuPicker(
                        options: assetCollections,
                        selection: $selectedCollection,
                        title: { $0?.localizedTitle ?? "Album" }
                    )

                case .file:
                    Text(L10n.FilePicker.title)
                        .font(.title2semibold)
                        .foregroundStyle(Color.Material.Text.main)
                }
            }
        }
        .toolbarBackground(.hidden, for: .navigationBar)
        .task {
            loadCollections()

            for await state in await appStore.stateStream() {
                currentDialogId = state.conversation.current?.id ?? ""
                currentUserJid = state.accounts.list.filter { $0.isSelected }.first?.bareJidStr
                maxAttachmentSizeBytes = state.login.maxAttachmentSizeBytes
                attachmentError = state.conversation.attachmentError
            }
        }
        .task {
            for await container in exportService.containers {
                await appStore.send(.conversation(.sendAttachment(container)))
                router.dismissScreen()
            }
        }
        .task {
            for await _ in exportService.errors {
                showAttachmentErrorAlert()
            }
        }
        .onChange(of: attachmentError) { _, _ in
            showAttachmentErrorAlert()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)) { _ in
            photoAuthorizationStatus = PHPhotoLibrary.authorizationStatus(for: .readWrite)
            if photoAuthorizationStatus == .authorized || photoAuthorizationStatus == .limited {
                loadCollections()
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
        for fetchResult in [smartAlbums, userAlbums] {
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

private struct MediaPermissionDeniedView: View {
    var body: some View {
        VStack(spacing: UIConstants.defaultSpacing) {
            Text(L10n.MediaPicker.Access.denied)
                .font(.body2semibold)
                .foregroundStyle(Color.Material.Text.main)
                .multilineTextAlignment(.center)

            Button(L10n.MediaPicker.ManageSheet.changeSettings) {
                guard let url = URL(string: UIApplication.openSettingsURLString), UIApplication.shared.canOpenURL(url) else { return }
                UIApplication.shared.open(url, options: [:], completionHandler: nil)
            }
            .buttonStyle(MicroButtonStyle())
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(UIConstants.defaultPadding)
    }
}

private struct LimitedPicker: UIViewControllerRepresentable {
    func makeUIViewController(context _: Context) -> UIViewController {
        UIViewController()
    }

    func updateUIViewController(_ uiViewController: UIViewController, context _: Context) {
        PHPhotoLibrary.shared().presentLimitedLibraryPicker(from: uiViewController)
    }
}

private struct MediaSendingBar: View {
    let sendAction: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Divider()

            HStack(spacing: 0) {
                Spacer()

                Image(systemName: "paperplane.fill")
                    .font(.title2)
                    .foregroundStyle(Color.Material.Elements.active)
                    .frame(width: 24, height: 24)
                    .tappablePadding(.symmetric(8)) {
                        sendAction()
                    }
            }
            .padding(UIConstants.defaultPadding)
            .overlay {
                Text(L10n.MediaPicker.send)
                    .font(.body2)
                    .foregroundStyle(Color.Material.Text.main)
            }
        }
        .frame(height: UIConstants.tabBarHeight)
        .background(.ultraThinMaterial)
    }
}
