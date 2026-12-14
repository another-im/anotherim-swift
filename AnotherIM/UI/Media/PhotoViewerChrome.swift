import SwiftUI

/// who sent the picture and when, over it
struct PhotoViewerTitle: View {
    let item: PhotoViewerItem?

    var body: some View {
        VStack(spacing: SharedStyle.Space.x2) {
            if let item {
                Text(item.sender)
                    .font(SharedStyle.Fonts.subheadline.weight(.semibold))
                Text(item.message.date.formatted(date: .abbreviated, time: .shortened))
                    .font(SharedStyle.Fonts.caption)
                    .opacity(0.7)
            }
        }
        .lineLimit(1)
        .foregroundStyle(.white)
        .padding(.horizontal, SharedStyle.Space.x48 + SharedStyle.Space.x12)
        .frame(maxWidth: .infinity, minHeight: 44)
        .padding(.top, SharedStyle.Space.x8)
        .padding(.bottom, SharedStyle.Space.x24)
        .background(LinearGradient(colors: [.black.opacity(0.6), .clear], startPoint: .top, endPoint: .bottom).ignoresSafeArea())
    }
}

/// the message's words and what can be done with the picture, under it
struct PhotoViewerFooter: View {
    let caption: String?
    let notice: String?
    let canAct: Bool
    let canShowInChat: Bool
    let onShare: () -> Void
    let onSave: () -> Void
    let onShowInChat: () -> Void

    static let empty = PhotoViewerFooter(
        caption: nil,
        notice: nil,
        canAct: false,
        canShowInChat: false,
        onShare: {},
        onSave: {},
        onShowInChat: {}
    )

    var body: some View {
        VStack(alignment: .leading, spacing: SharedStyle.Space.x8) {
            if let caption {
                Text(caption)
                    .font(SharedStyle.Fonts.messageText)
                    .lineLimit(4)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, SharedStyle.Space.x16)
            }
            ZStack {
                if let notice {
                    Text(notice)
                        .font(SharedStyle.Fonts.subheadline)
                        .transition(.opacity)
                }
                HStack {
                    Button(action: onShare) {
                        Image(systemName: "square.and.arrow.up")
                            .frame(width: 44, height: 44)
                    }
                    .disabled(!canAct)
                    .accessibilityLabel(String(localized: .chatAttachmentsShare))
                    Spacer()
                    Menu {
                        Button(.globalSave, systemImage: ChatAttachmentActions.saveGlyph, action: onSave)
                            .disabled(!canAct)
                        if canShowInChat {
                            Button(String(localized: "Gallery.showInChat", defaultValue: "Show in Chat"), systemImage: "bubble.left", action: onShowInChat)
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                            .frame(width: 44, height: 44)
                    }
                    .accessibilityLabel(String(localized: "ContactInfo.tile.more", defaultValue: "More"))
                }
                .font(SharedStyle.Fonts.glyph)
                .padding(.horizontal, SharedStyle.Space.x8)
            }
        }
        .foregroundStyle(.white)
        .tint(.white)
        .padding(.top, SharedStyle.Space.x24)
        .padding(.bottom, SharedStyle.Space.x4)
        .background(LinearGradient(colors: [.clear, .black.opacity(0.6)], startPoint: .top, endPoint: .bottom).ignoresSafeArea())
        .animation(.easeInOut(duration: 0.2), value: notice)
    }
}
