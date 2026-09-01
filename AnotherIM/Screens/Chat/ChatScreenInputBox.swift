import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct ChatScreenInputBox: View {
    @FocusState.Binding var isFocused: Bool
    let isEnabled: Bool
    let canAttach: Bool
    let allowsFileAttachments: Bool
    let autofocusAllowed: Bool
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
        VStack(alignment: .leading, spacing: SharedStyle.Spacing.small) {
            attachmentStrip
            inputRow
        }
        .contentShape(Rectangle())
        .confirmationDialog(
            String(localized: .chatAttachmentsSourceTitle),
            isPresented: $showsAttachmentSources,
            titleVisibility: .visible
        ) {
            Button(String(localized: .chatAttachmentsSourcePhotoVideo), systemImage: "photo.on.rectangle") {
                showsPhotoPicker = true
            }
            if allowsFileAttachments {
                Button(String(localized: .chatAttachmentsSourceFile), systemImage: "doc") {
                    showsFilePicker = true
                }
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
        .onAppear(perform: autofocusIfNeeded)
        .onChange(of: isEnabled) { _, isEnabled in
            if isEnabled {
                autofocusIfNeeded()
            } else {
                isFocused = false
            }
        }
    }
}

private extension ChatScreenInputBox {
    @ViewBuilder
    var attachmentStrip: some View {
        if !attachments.isEmpty || isPreparingAttachments {
            ScrollView(.horizontal) {
                LazyHStack(spacing: SharedStyle.Spacing.small) {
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
        HStack(alignment: .bottom, spacing: SharedStyle.Spacing.medium) {
            TextInputActionButton(
                iconName: "plus",
                foregroundStyle: canOpenAttachmentPicker
                    ? SharedStyle.Colors.Elements.active
                    : SharedStyle.Colors.Elements.inactive,
                action: {
                    showsAttachmentSources = true
                }
            )
            .disabled(!canOpenAttachmentPicker)

            TextField(
                "",
                text: $text,
                prompt: Text(String(localized: .chatTextfieldPrompt))
                    .foregroundStyle(SharedStyle.Colors.Shape.separator),
                axis: .vertical
            )
            .textFieldStyle(.plain)
            .font(SharedStyle.Fonts.body1)
            .foregroundStyle(SharedStyle.Colors.Text.main)
            .tint(SharedStyle.Colors.Shape.black)
            .focused($isFocused)
            .lineLimit(1 ... 10)
            .padding(.horizontal, SharedStyle.Padding.medium)
            .padding(.vertical, SharedStyle.Padding.small)
            .materialBackground()
            .disabled(!isEnabled || isSending || attachmentBlocksText)
            .onChange(of: text) { _, value in
                onChanged(value)
            }

            TextInputActionButton(
                iconName: hasContent ? "paperplane.fill" : "paperplane",
                foregroundStyle: canSend
                    ? SharedStyle.Colors.Elements.active
                    : SharedStyle.Colors.Elements.inactive,
                action: sendMessage
            )
            .disabled(!canSend)
        }
        .opacity(isEnabled ? 1 : 0.45)
    }

    func autofocusIfNeeded() {
        guard autofocusAllowed, isEnabled else { return }
        withTransaction(Transaction(animation: nil)) {
            isFocused = true
        }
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
                HStack(spacing: SharedStyle.Spacing.small) {
                    Image(systemName: "doc.fill")
                        .font(SharedStyle.Fonts.icon)
                        .foregroundStyle(SharedStyle.Colors.Elements.active)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(attachment.name)
                            .font(SharedStyle.Fonts.body3)
                            .foregroundStyle(SharedStyle.Colors.Text.main)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Text(attachment.plainByteCount.formatted(.byteCount(style: .file)))
                            .font(SharedStyle.Fonts.sub1)
                            .foregroundStyle(SharedStyle.Colors.Text.sub)
                    }
                }
                .padding(.horizontal, SharedStyle.Padding.small)
                .frame(width: 168, height: 56, alignment: .leading)
            }
        }
        .materialBackground()
        .clipShape(RoundedRectangle(cornerRadius: SharedStyle.CornerRadius.default))
        .overlay(alignment: .topTrailing) {
            Button(action: onRemove) {
                Image(systemName: "xmark.circle.fill")
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(SharedStyle.Colors.Text.main, SharedStyle.Colors.Background.light)
                    .background(
                        Circle()
                            .fill(SharedStyle.Colors.Background.light)
                    )
            }
            .disabled(!isEnabled)
            .padding(2)
            .accessibilityLabel(.chatAttachmentsRemove)
        }
    }
}

private struct AttachmentDraftMediaPreview: View {
    let attachment: MessageAttachmentDraft

    var body: some View {
        ZStack {
            if let data = attachment.thumbnailData, let image = UIImage(data: data) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Image(systemName: attachment.isVideo ? "video.fill" : "photo.fill")
                    .foregroundStyle(SharedStyle.Colors.Elements.active)
            }
            if attachment.isVideo {
                Image(systemName: "play.fill")
                    .foregroundStyle(SharedStyle.Colors.Text.main)
                    .shadow(radius: 2)
            }
        }
        .frame(width: 56, height: 56)
        .clipped()
    }
}

private struct TextInputActionButton: View {
    let iconName: String
    let foregroundStyle: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: iconName)
                .font(SharedStyle.Fonts.icon)
                .foregroundStyle(foregroundStyle)
                .symbolRenderingMode(.monochrome)
                .contentShape(Rectangle())
        }
        .padding(SharedStyle.Padding.small)
        .materialBackground()
    }
}
