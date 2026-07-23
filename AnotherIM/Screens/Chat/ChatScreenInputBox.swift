import PhotosUI
import QuickLookThumbnailing
import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct ChatScreenInputBox: View {
    @FocusState.Binding var isFocused: Bool
    let isEnabled: Bool
    let canAttach: Bool
    let attachmentLimit: Int
    let allowsAttachmentCaption: Bool
    let attachments: [MessageAttachmentDraft]
    let isPreparingAttachments: Bool
    let onChanged: @MainActor (String) -> Void
    let onAddPhotos: @MainActor ([PhotosPickerItem]) async -> Void
    let onAddFiles: @MainActor ([URL]) async -> Void
    let onRemoveAttachment: @MainActor (MessageAttachmentDraft) -> Void
    let onPickerError: @MainActor (any Error) -> Void
    let onSend: @MainActor (String) async -> Bool

    @State private var text = ""
    @State private var isSending = false
    @State private var showsAttachmentSources = false
    @State private var showsPhotoPicker = false
    @State private var showsFilePicker = false
    @State private var selectedPhotos: [PhotosPickerItem] = []

    var body: some View {
        VStack(alignment: .leading, spacing: UIConstants.Spacing.small) {
            attachmentStrip
            inputRow
        }
        .contentShape(Rectangle())
        .confirmationDialog(
            L10n.Chat.Attachments.Source.title,
            isPresented: $showsAttachmentSources,
            titleVisibility: .visible
        ) {
            Button(L10n.Chat.Attachments.Source.photoVideo, systemImage: "photo.on.rectangle") {
                showsPhotoPicker = true
            }
            Button(L10n.Chat.Attachments.Source.file, systemImage: "doc") {
                showsFilePicker = true
            }
        }
        .photosPicker(
            isPresented: $showsPhotoPicker,
            selection: $selectedPhotos,
            maxSelectionCount: max(1, remainingAttachmentCount),
            matching: .any(of: [.images, .videos]),
            preferredItemEncoding: .current
        )
        .fileImporter(
            isPresented: $showsFilePicker,
            allowedContentTypes: [.data],
            allowsMultipleSelection: remainingAttachmentCount > 1,
            onCompletion: handleFileSelection
        )
        .onChange(of: selectedPhotos) { _, items in
            guard !items.isEmpty else { return }
            let selected = Array(items.prefix(remainingAttachmentCount))
            Task { @MainActor in
                await onAddPhotos(selected)
                selectedPhotos = []
            }
        }
        .onChange(of: isEnabled) { _, isEnabled in
            guard !isEnabled else { return }
            isFocused = false
        }
    }
}

private extension ChatScreenInputBox {
    @ViewBuilder
    var attachmentStrip: some View {
        if !attachments.isEmpty || isPreparingAttachments {
            ScrollView(.horizontal) {
                LazyHStack(spacing: UIConstants.Spacing.small) {
                    ForEach(attachments) { attachment in
                        AttachmentDraftPreview(
                            attachment: attachment,
                            isEnabled: !isSending && !isPreparingAttachments,
                            onRemove: {
                                onRemoveAttachment(attachment)
                            }
                        )
                    }
                    if isPreparingAttachments {
                        ProgressView()
                            .frame(width: 56, height: 56)
                            .materialBackground()
                    }
                }
            }
            .scrollIndicators(.hidden)
            .frame(height: 56)
        }
    }

    var inputRow: some View {
        HStack(alignment: .bottom, spacing: UIConstants.Spacing.medium) {
            TextInputActionButton(
                iconName: "plus",
                foregroundStyle: canOpenAttachmentPicker
                    ? Color.Material.Elements.active
                    : Color.Material.Elements.inactive,
                action: {
                    showsAttachmentSources = true
                }
            )
            .disabled(!canOpenAttachmentPicker)

            TextField(
                "",
                text: $text,
                prompt: Text(L10n.Chat.textfieldPrompt)
                    .foregroundStyle(Color.Material.Shape.separator),
                axis: .vertical
            )
                .textFieldStyle(.plain)
                .font(.body1)
                .foregroundStyle(Color.Material.Text.main)
                .tint(Color.Material.Shape.black)
                .focused($isFocused)
                .lineLimit(1 ... 10)
                .padding(.horizontal, UIConstants.Padding.medium)
                .padding(.vertical, UIConstants.Padding.small)
                .materialBackground()
                .disabled(!isEnabled || isSending || attachmentBlocksText)
                .onChange(of: text) { _, value in
                    onChanged(value)
                }

            TextInputActionButton(
                iconName: hasContent ? "paperplane.fill" : "paperplane",
                foregroundStyle: canSend
                    ? Color.Material.Elements.active
                    : Color.Material.Elements.inactive,
                action: sendMessage
            )
            .disabled(!canSend)
        }
        .opacity(isEnabled ? 1 : 0.45)
    }

    var trimmedText: String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var hasContent: Bool {
        !trimmedText.isEmpty || !attachments.isEmpty
    }

    var canSend: Bool {
        guard isEnabled, !isSending, !isPreparingAttachments, hasContent else { return false }
        guard !attachments.isEmpty else { return true }
        return attachmentLimit > 0
            && attachments.count <= attachmentLimit
            && (allowsAttachmentCaption || trimmedText.isEmpty)
    }

    var canOpenAttachmentPicker: Bool {
        canAttach && (allowsAttachmentCaption || trimmedText.isEmpty)
    }

    var attachmentBlocksText: Bool {
        !allowsAttachmentCaption && !attachments.isEmpty
    }

    var remainingAttachmentCount: Int {
        max(0, attachmentLimit - attachments.count)
    }

    func sendMessage() {
        guard canSend else { return }
        let message = trimmedText
        isSending = true
        Task { @MainActor in
            let sent = await onSend(message)
            if sent {
                text = ""
            }
            isSending = false
        }
    }

    func handleFileSelection(_ result: Result<[URL], any Error>) {
        switch result {
        case .success(let urls):
            let selected = Array(urls.prefix(remainingAttachmentCount))
            guard !selected.isEmpty else { return }
            Task { @MainActor in
                await onAddFiles(selected)
            }

        case .failure(let error):
            onPickerError(error)
        }
    }
}

private struct AttachmentDraftPreview: View {
    let attachment: MessageAttachmentDraft
    let isEnabled: Bool
    let onRemove: () -> Void

    var body: some View {
        Group {
            if attachment.isImage || attachment.isVideo {
                AttachmentDraftMediaPreview(attachment: attachment)
            } else {
                HStack(spacing: UIConstants.Spacing.small) {
                    Image(systemName: "doc.fill")
                        .font(.icon)
                        .foregroundStyle(Color.Material.Elements.active)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(attachment.name)
                            .font(.body3)
                            .foregroundStyle(Color.Material.Text.main)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Text(attachment.byteCount.formatted(.byteCount(style: .file)))
                            .font(.sub1)
                            .foregroundStyle(Color.Material.Text.sub)
                    }
                }
                .padding(.horizontal, UIConstants.Padding.small)
                .frame(width: 168, height: 56, alignment: .leading)
            }
        }
        .materialBackground()
        .clipShape(RoundedRectangle(cornerRadius: UIConstants.CornerRadius.default))
        .overlay(alignment: .topTrailing) {
            Button(action: onRemove) {
                Image(systemName: "xmark.circle.fill")
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(Color.Material.Text.main, Color.Material.Background.light)
                    .background(Circle().fill(Color.Material.Background.light))
            }
            .disabled(!isEnabled)
            .padding(2)
            .accessibilityLabel(L10n.Chat.Attachments.remove)
        }
    }
}

private struct AttachmentDraftMediaPreview: View {
    let attachment: MessageAttachmentDraft

    @State private var image: UIImage?
    @State private var didFinishLoading = false

    var body: some View {
        ZStack {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else if didFinishLoading {
                Image(systemName: attachment.isVideo ? "video.fill" : "photo.fill")
                    .foregroundStyle(Color.Material.Elements.active)
            } else {
                ProgressView()
            }
            if attachment.isVideo {
                Image(systemName: "play.fill")
                    .foregroundStyle(Color.Material.Text.main)
                    .shadow(radius: 2)
            }
        }
        .frame(width: 56, height: 56)
        .clipped()
        .task(id: attachment.id) {
            image = nil
            didFinishLoading = false
            let request = QLThumbnailGenerator.Request(
                fileAt: attachment.sourceURL,
                size: CGSize(width: 56, height: 56),
                scale: UIScreen.main.scale,
                representationTypes: .thumbnail
            )
            image = try? await QLThumbnailGenerator.shared
                .generateBestRepresentation(for: request)
                .uiImage
            didFinishLoading = true
        }
    }
}

private struct TextInputActionButton: View {
    let iconName: String
    let foregroundStyle: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: iconName)
                .font(.icon)
                .foregroundStyle(foregroundStyle)
                .symbolRenderingMode(.monochrome)
                .contentShape(Rectangle())
        }
        .padding(UIConstants.Padding.small)
        .materialBackground()
    }
}
