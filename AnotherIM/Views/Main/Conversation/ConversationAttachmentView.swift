import another_xmpp_swift
import PDFKit
import QuickLook
import SwiftUI

struct ConversationAttachmentView: View {
    @Environment(\.router) var router

    let message: Message
    @State private var attachment: FileContainer?

    var body: some View {
        Group {
            if let attachment {
                LoadedAttachmentView(attachment: attachment)
                    .onTapGesture {
                        router.showScreen(.sheet) { _ in
                            AttachmentPreviewView(
                                container: attachment
                            )
                        }
                    }
            } else {
                ProgressView()
                    .padding(.vertical, UIConstants.defaultPadding)
                    .onLoad {
                        Task {
                            await appStore.send(.conversation(.loadAttachment(
                                dialogId: message.dialogId,
                                messageId: message.id,
                                uuid: message.attachment?.id ?? ""
                            )))
                        }
                    }
                    .task {
                        for await state in await appStore.stateStream() {
                            if let attachment, !attachment.isEncrypted {
                                continue
                            }
                            if let container = state.conversation.attachments[message.id] {
                                if container.isEncrypted, let keys = message.attachmentKeys {
                                    var container = container
                                    try? container.container.decrypt(with: keys)
                                    attachment = container.container
                                } else {
                                    attachment = container.container
                                }
                            }
                        }
                    }
            }
        }
        .animation(.easeInOut(duration: 0.3), value: attachment)
    }
}

private struct LoadedAttachmentView: View {
    let attachment: FileContainer

    var body: some View {
        switch attachment.filetype {
        case "jpg", "jpeg", "png":
            if let data = attachment.thumbnail, let uiImage = UIImage(data: data) {
                Image(uiImage: uiImage)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .frame(maxWidth: 200)
                    .clipShape(
                        RoundedRectangle(cornerRadius: UIConstants.defaultCornerRadius)
                    )
            } else {
                RoundedRectangle(cornerRadius: UIConstants.defaultCornerRadius)
                    .fill(Color.Material.Elements.inactive)
                    .frame(width: 200, height: 200)
            }

        default:
            HStack(alignment: .top, spacing: UIConstants.defaultSpacing) {
                fileIcon()
                    .font(.head1r)
                    .foregroundStyle(Color.Material.Elements.active)

                VStack(alignment: .leading, spacing: UIConstants.smallSpacing) {
                    Text("\(attachment.uuid).\(attachment.filetype)")
                        .font(.body3semibold)
                        .foregroundStyle(Color.Material.Text.main)
                        .multilineTextAlignment(.leading)

                    Text(getFileSizeString())
                        .font(.body3)
                        .foregroundStyle(Color.Material.Chat.systemText)
                }
            }
            .padding(UIConstants.defaultPadding)
        }
    }

    private func fileIcon() -> Image {
        switch attachment.filetype {
        case "jpg", "jpeg", "png":
            Image(systemName: "photo")

        case "mov", "mp4":
            Image(systemName: "video.square")

        case "pdf":
            Image(systemName: "richtext.page")

        case "txt":
            Image(systemName: "text.document")

        default:
            Image(systemName: "document")
        }
    }

    private func getFileSizeString() -> String {
        let fileSizeCount = Int64(attachment.file.count)
        return ByteCountFormatter().string(fromByteCount: fileSizeCount)
    }
}

private struct AttachmentPreviewView: View {
    @Environment(\.router) var router

    let container: FileContainer

    var body: some View {
        content
            .ignoresSafeArea(edges: .bottom)
            .background(Color.Material.Background.light)
            .navigationBarBackButtonHidden()
            .toolbar {
                ToolbarItem(placement: .navigation) {
                    Button {
                        router.dismissScreen()
                    } label: {
                        Image(systemName: "xmark")
                    }
                }
            }
            .toolbarBackground(Material.ultraThin, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
    }

    @ViewBuilder
    private var content: some View {
        switch container.filetype {
        case "jpg", "jpeg", "png":
            ZoomableImageView(image: UIImage(data: container.file) ?? UIImage())

        case "mov", "mp4":
            EmptyView()

        case "pdf":
            PDFPreviewView(data: container.file)

        case "txt":
            TextContentView(contentData: container.file)

        default:
            ZStack(alignment: .center) {
                Color.Material.Background.dark
                    .ignoresSafeArea()

                Text(L10n.Conversation.Attachment.previewErrorText(container.filetype))
            }
        }
    }
}

private struct ZoomableImageView: View {
    let image: UIImage

    private let minScale: CGFloat = 1.0
    private let maxScale: CGFloat = 4.0

    @State private var scale: CGFloat = 1.0
    @State private var offset: CGSize = .zero
    @State private var lastScale: CGFloat = 1.0
    @State private var lastOffset: CGSize = .zero

    var body: some View {
        GeometryReader { proxy in
            Image(uiImage: image)
                .resizable()
                .scaledToFit()
                .frame(width: proxy.size.width, height: proxy.size.height, alignment: .top)
                .scaleEffect(scale)
                .offset(offset)
                .gesture(
                    MagnificationGesture()
                        .onChanged { value in
                            let clampedScale = clampScale(lastScale * value)
                            scale = clampedScale
                            offset = clampOffset(offset, in: proxy.size, at: clampedScale)
                        }
                        .onEnded { _ in
                            scale = clampScale(scale)
                            lastScale = scale
                            offset = clampOffset(offset, in: proxy.size, at: scale)
                            lastOffset = offset

                            if scale <= minScale + 0.001 {
                                withAnimation(.easeOut(duration: 0.2)) {
                                    resetTransform()
                                }
                            }
                        }
                )
                .simultaneousGesture(
                    DragGesture()
                        .onChanged { value in
                            let nextOffset = CGSize(
                                width: lastOffset.width + value.translation.width,
                                height: lastOffset.height + value.translation.height
                            )
                            offset = clampOffset(nextOffset, in: proxy.size, at: scale)
                        }
                        .onEnded { _ in
                            offset = clampOffset(offset, in: proxy.size, at: scale)
                            lastOffset = offset
                        }
                )
                .simultaneousGesture(
                    TapGesture(count: 2)
                        .onEnded {
                            withAnimation(.easeOut(duration: 0.2)) {
                                resetTransform()
                            }
                        }
                )
                .ignoresSafeArea()
        }
    }

    private func clampScale(_ candidate: CGFloat) -> CGFloat {
        min(max(candidate, minScale), maxScale)
    }

    private func clampOffset(_ candidate: CGSize, in containerSize: CGSize, at scale: CGFloat) -> CGSize {
        let maxOffset = maxOffset(in: containerSize, at: scale)

        return CGSize(
            width: min(max(candidate.width, -maxOffset.width), maxOffset.width),
            height: min(max(candidate.height, -maxOffset.height), maxOffset.height)
        )
    }

    private func maxOffset(in containerSize: CGSize, at scale: CGFloat) -> CGSize {
        let fittedSize = fittedImageSize(in: containerSize)
        let scaledWidth = fittedSize.width * scale
        let scaledHeight = fittedSize.height * scale

        let horizontalOffset = max((scaledWidth - containerSize.width) / 2, 0)
        let verticalOffset = max((scaledHeight - containerSize.height) / 2, 0)

        return CGSize(width: horizontalOffset, height: verticalOffset)
    }

    private func fittedImageSize(in containerSize: CGSize) -> CGSize {
        guard image.size.width > 0, image.size.height > 0, containerSize.width > 0, containerSize.height > 0 else {
            return containerSize
        }

        let imageAspectRatio = image.size.width / image.size.height
        let containerAspectRatio = containerSize.width / containerSize.height

        if imageAspectRatio > containerAspectRatio {
            let width = containerSize.width
            let height = width / imageAspectRatio
            return CGSize(width: width, height: height)
        } else {
            let height = containerSize.height
            let width = height * imageAspectRatio
            return CGSize(width: width, height: height)
        }
    }

    private func resetTransform() {
        scale = minScale
        lastScale = minScale
        offset = .zero
        lastOffset = .zero
    }
}

private struct PDFPreviewView: UIViewRepresentable {
    let data: Data

    func makeUIView(context _: Context) -> PDFView {
        let pdfView = PDFView()
        pdfView.autoScales = true
        pdfView.displayMode = .singlePageContinuous
        pdfView.displayDirection = .vertical
        pdfView.backgroundColor = .black
        pdfView.document = PDFDocument(data: data)
        return pdfView
    }

    func updateUIView(_: PDFView, context _: Context) {}
}

private struct TextContentView: View {
    let contentData: Data

    var body: some View {
        ScrollView {
            Text(textContent(data: contentData))
                .font(.body2)
                .foregroundStyle(Color.Material.Text.main)
                .multilineTextAlignment(.leading)
                .padding(UIConstants.defaultPadding)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Color.Material.Background.dark)
    }

    private func textContent(data: Data) -> String {
        String(data: data, encoding: .utf8) ?? ""
    }
}

// if message.status == .error {
//     failed
// } else {
//     switch attachment.type {
//     case .image:
//         AsyncImage(url: attachment.thumbnailPath) { image in
//             image
//                 .resizable()
//                 .aspectRatio(contentMode: .fit)
//                 .frame(width: Const.attachmentPreviewSize, height: Const.attachmentPreviewSize)
//         } placeholder: {
//             placeholder
//         }
//         .frame(width: Const.attachmentPreviewSize, height: Const.attachmentPreviewSize)
//
//     case .video:
//         if let file = attachment.localPath {
//             VideoPlayerView(url: file)
//                 .frame(width: Const.attachmentPreviewSize, height: Const.attachmentPreviewSize)
//         } else {
//             placeholder
//         }
//
//     case .file:
//         if let file = attachment.localPath {
//             DocumentPreview(url: file)
//                 .frame(width: Const.attachmentPreviewSize, height: Const.attachmentPreviewSize)
//         } else {
//             placeholder
//         }
//
//     default:
//         placeholder
//     }
// }

// @ViewBuilder private var placeholder: some View {
//     Rectangle()
//         .foregroundStyle(Color.Material.Background.dark)
//         .frame(width: Const.attachmentPreviewSize, height: Const.attachmentPreviewSize)
//         .overlay {
//             ZStack {
//                 ProgressView()
//                     .scaleEffect(1.5)
//                     .progressViewStyle(CircularProgressViewStyle(tint: .Material.Elements.active))
//                 let imageName = progressImageName(attachment.type)
//                 Image(systemName: imageName)
//                     .font(.body1)
//                     .foregroundStyle(Color.Material.Elements.active)
//             }
//         }
// }
//
// @ViewBuilder private var failed: some View {
//     Rectangle()
//         .foregroundStyle(Color.Material.Background.dark)
//         .frame(width: Const.attachmentPreviewSize, height: Const.attachmentPreviewSize)
//         .overlay {
//             ZStack {
//                 VStack {
//                     Text(L10n.Attachment.Downloading.retry)
//                         .font(.body3)
//                         .foregroundStyle(Color.Rainbow.red500)
//                     Image(systemName: "exclamationmark.arrow.triangle.2.circlepath")
//                         .font(.body1)
//                         .foregroundStyle(Color.Rainbow.red500)
//                 }
//             }
//         }
//         .onTapGesture {
//             Task {
//                 try? await message.setStatus(.pending)
//             }
//         }
// }
//
// private func progressImageName(_ type: AttachmentType) -> String {
//     switch type {
//     case .image:
//         return "photo"
//
//     case .audio:
//         return "music.note"
//
//     case .video:
//         return "film"
//
//     case .file:
//         return "doc"
//     }
// }
//
// private func thumbnail() -> Image? {
//     guard let thumbnailPath = attachment.thumbnailPath else { return nil }
//     guard let uiImage = UIImage(contentsOfFile: thumbnailPath.path()) else { return nil }
//     return Image(uiImage: uiImage)
// }

// private struct EmbededMapView: View {
//     let location: CLLocationCoordinate2D
//
//     var body: some View {
//         Map(
//             coordinateRegion: .constant(MKCoordinateRegion(center: location, span: MKCoordinateSpan(latitudeDelta: 0.01, longitudeDelta: 0.01))),
//             interactionModes: [],
//             showsUserLocation: false,
//             userTrackingMode: .none,
//             annotationItems: [location],
//             annotationContent: { _ in
//                 MapMarker(coordinate: location, tint: .blue)
//             }
//         )
//         .frame(width: Const.mapPreviewSize, height: Const.mapPreviewSize)
//         .onTapGesture {
//             let mapItem = MKMapItem(placemark: MKPlacemark(coordinate: location))
//             mapItem.name = "Location"
//             mapItem.openInMaps(launchOptions: [MKLaunchOptionsDirectionsModeKey: MKLaunchOptionsDirectionsModeDriving])
//         }
//     }
// }

// private struct ContactView: View {
//     // let message: Message
//
//     var body: some View {
//         VStack {
//             ZStack {
//                 Circle()
//                     .frame(width: 44, height: 44)
//                     .foregroundStyle(contactName.firstLetterColor)
//                 Text(contactName.firstLetter)
//                     .foregroundStyle(.white)
//                     .font(.body1)
//             }
//             // Text(message.body?.getContactJid ?? "...")
//             //     .font(.body2)
//             //     .foregroundStyle(Color.Material.Text.main)
//             //     .multilineTextAlignment(.leading)
//         }
//         .padding()
//         .onTapGesture {
//             // TODO: Jump to add roster from here
//         }
//     }
//
//     private var contactName: String {
//         // message.body?.getContactJid ?? "?"
//         "???"
//     }
// }

// TODO: Make video player better!
// private struct VideoPlayerView: UIViewControllerRepresentable {
//     let url: URL
//
//     func makeUIViewController(context _: Context) -> AVPlayerViewController {
//         let controller = AVPlayerViewController()
//         controller.player = AVPlayer(url: url)
//         controller.allowsPictureInPicturePlayback = true
//         return controller
//     }
//
//     func updateUIViewController(_: AVPlayerViewController, context _: Context) {
//         // Update the controller if needed.
//     }
// }

// struct DocumentPreview: UIViewControllerRepresentable {
//     var url: URL
//
//     func makeUIViewController(context: Context) -> QLPreviewController {
//         let controller = QLPreviewController()
//         controller.dataSource = context.coordinator
//         return controller
//     }
//
//     func updateUIViewController(_: QLPreviewController, context _: Context) {
//         // Update the controller if needed.
//     }
//
//     func makeCoordinator() -> Coordinator {
//         Coordinator(self)
//     }
//
//     class Coordinator: NSObject, QLPreviewControllerDataSource {
//         var parent: DocumentPreview
//
//         init(_ parent: DocumentPreview) {
//             self.parent = parent
//         }
//
//         func numberOfPreviewItems(in _: QLPreviewController) -> Int {
//             1
//         }
//
//         func previewController(_: QLPreviewController, previewItemAt _: Int) -> QLPreviewItem {
//             parent.url as QLPreviewItem
//         }
//     }
// }
