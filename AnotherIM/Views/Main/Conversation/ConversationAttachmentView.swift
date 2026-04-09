import another_xmpp_swift
import PDFKit
import SwiftUI

// private enum AttachmentBubbleLayout {
//     static let imageSide = UIScreen.main.bounds.width * 0.75
//     static let videoSide = UIScreen.main.bounds.width * 0.45
// }

struct ConversationAttachmentView: View {
    @Environment(\.router) var router

    @State private var attachment: FileContainer?

    let message: Message

    var body: some View {
        Group {
            if let attachment {
                LoadedAttachmentView(attachment: attachment)
                    .onTapGesture {
                        router.showScreen(.sheet) { _ in
                            AttachmentPreviewView(container: attachment)
                        }
                    }
            } else {
                AttachmentLoadingPlaceholderView(side: placeholderWitdh)
            }
        }
        .task(id: message.id) {
            await loadAttachmentIfNeeded()
        }
    }

    private func loadAttachmentIfNeeded() async {
        guard attachment == nil else { return }
        guard let attachmentID = message.attachment?.id, !attachmentID.isEmpty else { return }

        await appStore.send(.conversation(.loadAttachment(
            dialogId: message.dialogId,
            messageId: message.id,
            uuid: attachmentID
        )))

        for await state in await appStore.stateStream() {
            guard !Task.isCancelled else { return }
            guard let container = state.conversation.attachments[message.id]?.container else { continue }

            attachment = resolvedAttachment(from: container)
            return
        }
    }

    private func resolvedAttachment(from container: FileContainer) -> FileContainer {
        guard container.isEncrypted, let keys = message.attachmentKeys else {
            return container
        }

        var decryptedContainer = container
        try? decryptedContainer.decrypt(with: keys)
        return decryptedContainer
    }

    private var placeholderWitdh: Double {
        UIScreen.main.bounds.width * 0.75
    }
}

private struct AttachmentLoadingPlaceholderView: View {
    let side: CGFloat

    var body: some View {
        RoundedRectangle(cornerRadius: UIConstants.defaultCornerRadius)
            .fill(Color.Material.Elements.inactive)
            .frame(width: side, height: side)
            .overlay {
                ProgressView()
                    .controlSize(.small)
            }
    }
}

private struct AttachmentVideoPlaceholderView: View {
    var body: some View {
        RoundedRectangle(cornerRadius: UIConstants.defaultCornerRadius)
            .fill(Color.Material.Elements.inactive)
            .frame(width: placeholderWitdh, height: placeholderWitdh)
    }

    private var placeholderWitdh: Double {
        UIScreen.main.bounds.width * 0.75
    }
}

private struct LoadedAttachmentView: View {
    private static let byteCountFormatter = ByteCountFormatter()

    let attachment: FileContainer

    var body: some View {
        switch attachment.filetype {
        case "jpg", "jpeg", "png":
            AttachmentSquareImageView(imageData: attachment.thumbnail ?? attachment.file)

        case "mov", "mp4":
            AttachmentVideoPlaceholderView()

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

                    Text(fileSizeString)
                        .font(.body3)
                        .foregroundStyle(Color.Material.Chat.systemText)
                }
            }
            .padding(UIConstants.defaultPadding)
        }
    }

    private var fileSizeString: String {
        Self.byteCountFormatter.string(fromByteCount: Int64(attachment.file.count))
    }

    private func fileIcon() -> Image {
        switch attachment.filetype {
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
            AttachmentPreviewImageView(imageData: container.file)

        case "mov", "mp4":
            EmptyView()

        case "pdf":
            PDFPreviewView(data: container.file)

        case "txt":
            TextContentView(contentData: container.file)

        default:
            ZStack {
                Color.Material.Background.dark
                    .ignoresSafeArea()

                Text(L10n.Conversation.Attachment.previewErrorText(container.filetype))
            }
        }
    }
}

struct ZoomableImageView: View {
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

        return CGSize(
            width: max((scaledWidth - containerSize.width) / 2, 0),
            height: max((scaledHeight - containerSize.height) / 2, 0)
        )
    }

    private func fittedImageSize(in containerSize: CGSize) -> CGSize {
        guard image.size.width > 0, image.size.height > 0, containerSize.width > 0, containerSize.height > 0 else {
            return containerSize
        }

        let imageAspectRatio = image.size.width / image.size.height
        let containerAspectRatio = containerSize.width / containerSize.height

        if imageAspectRatio > containerAspectRatio {
            let width = containerSize.width
            return CGSize(width: width, height: width / imageAspectRatio)
        }

        let height = containerSize.height
        return CGSize(width: height * imageAspectRatio, height: height)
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
            Text(String(data: contentData, encoding: .utf8) ?? "")
                .font(.body2)
                .foregroundStyle(Color.Material.Text.main)
                .multilineTextAlignment(.leading)
                .padding(UIConstants.defaultPadding)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Color.Material.Background.dark)
    }
}
