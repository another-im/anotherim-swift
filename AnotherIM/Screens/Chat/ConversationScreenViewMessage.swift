// import SwiftUI
//
// // MARK: - Row
// struct ConversationScreenViewMessage: View {
//     let container: ConversationMessageContainerItem
//     // var onRetry: (Message) -> Void = { _ in }
//     // var onCopy: (Message) -> Void = { _ in }
//     // var onDelete: (Message) -> Void = { _ in }
//     // var loadAvatar: (Message) async throws -> UIImage? = { _ in nil }
//     // var loadAttachment: (Message) async throws -> UIImage? = { _ in nil }
//
//     var body: some View {
//         HStack(alignment: .bottom, spacing: UIConstants.smallSpacing) {
//             if isOwn {
//                 Spacer(minLength: 0)
//             }
//             leadingAccessory
//             bubbleColumn
//             if !isOwn {
//                 Spacer(minLength: 0)
//             }
//         }
//         .padding(.horizontal, UIConstants.smallPadding)
//         .padding(.vertical, 4)
//         .frame(maxWidth: .infinity, alignment: isOwn ? .trailing : .leading)
//         // .task(id: message.anchor) {
//         //     model.bind(message.anchor)
//         //     if showsAvatar {
//         //         model.loadAvatar {
//         //             try await loadAvatar(message)
//         //         }
//         //     }
//         //     if message.isAttachment {
//         //         model.loadAttachment {
//         //             try await loadAttachment(message)
//         //         }
//         //     }
//         // }
//     }
// }
//
// // MARK: - Layout Parts
// private extension ConversationScreenViewMessage {
//     @ViewBuilder
//     var leadingAccessory: some View {
//         if !isOwn && container.config.reservesAvatarSpace {
//             ZStack(alignment: .bottomLeading) {
//                 if container.config.showsAvatar {
//                     avatarView
//                 }
//             }
//             .frame(width: SharedListRowIconSize.extraSmall.size)
//         }
//     }
//
//     var bubbleColumn: some View {
//         bubbleView
//     }
//
//     var bubbleView: some View {
//         VStack(alignment: .leading, spacing: 0) {
//             senderNameView
//             messageContentContainer
//             metaRow
//         }
//         .background(bubbleBackground)
//         .clipShape(ConversationMessageBubble(isOwn: isOwn))
//         .contentShape(ConversationMessageBubble(isOwn: isOwn))
//         .frame(maxWidth: maxWidth, alignment: isOwn ? .trailing : .leading)
//         .contextMenu {
//             menuView
//         }
//     }
// }
//
// // MARK: - Bubble Content
// private extension ConversationScreenViewMessage {
//     @ViewBuilder
//     var senderNameView: some View {
//         if container.config.showsSenderName && !isOwn {
//             Text(container.config.senderDisplayName)
//                 .font(.body3)
//                 .foregroundStyle(Color.Material.Chat.inboundAttr.opacity(0.7))
//                 .lineLimit(1)
//                 .truncationMode(.middle)
//                 .padding(.leading, 10)
//                 .padding(.top, 4)
//                 .padding(.trailing, 4)
//         }
//     }
//
//     var messageContentContainer: some View {
//         messageContent
//             .padding(contentPadding)
//     }
//
//     @ViewBuilder
//     var messageContent: some View {
//         if container.message.isAttachment {
//             Text("Attachment will be shown later")
//                 .font(.body2)
//                 .foregroundStyle(Color.Material.Text.main)
//                 .lineLimit(nil)
//         } else if container.message.encryption == .omemoNotForThisDevice {
//             HStack(alignment: .top, spacing: 6) {
//                 Image(systemName: "iphone.slash")
//                     .frame(width: 16, alignment: .top)
//                     .padding(.top, 2)
//                 Text(container.message.body ?? "...")
//                     .multilineTextAlignment(.leading)
//                     .lineLimit(nil)
//             }
//             .font(.body2)
//             .foregroundStyle(Color.Material.Chat.systemText)
//         } else {
//             Text(container.message.body ?? "...")
//                 .font(.body2)
//                 .foregroundStyle(Color.Material.Text.main)
//                 .multilineTextAlignment(.leading)
//                 .lineLimit(nil)
//         }
//     }
//
//     // @ViewBuilder
//     // var attachmentContent: some View {
//     //     switch container.model.attachmentPhase {
//     //     case let .ready(image):
//     //         Image(uiImage: image)
//     //             .resizable()
//     //             .scaledToFill()
//     //             .frame(width: 180, height: 140)
//     //             .clipped()
//     //
//     //     case .loading:
//     //         ZStack {
//     //             RoundedRectangle(cornerRadius: 12)
//     //                 .fill(Color.Material.Chat.inbound)
//     //
//     //             ProgressView()
//     //         }
//     //         .frame(width: 180, height: 140)
//     //
//     //     default:
//     //         HStack(spacing: 8) {
//     //             Image(systemName: "paperclip")
//     //             Text("Attachment")
//     //                 .lineLimit(1)
//     //         }
//     //         .font(.body2)
//     //         .foregroundStyle(Color.Material.Text.main)
//     //         .padding(12)
//     //         .frame(width: 180, height: 140)
//     //     }
//     // }
// }
//
// // MARK: - Bubble Meta
// private extension ConversationScreenViewMessage {
//     var metaRow: some View {
//         HStack(spacing: UIConstants.smallSpacing) {
//             Text(ChatDateFormatting.chatBubbleTimeString(for: container.message.ts))
//                 .font(.sub1)
//                 .foregroundStyle(metaColor)
//                 .opacity(0.7)
//
//             if lockVisible {
//                 Image(systemName: "lock.fill")
//                     .font(.sub1)
//                     .foregroundStyle(metaColor)
//             }
//
//             if isOwn {
//                 statusView
//             }
//         }
//         .padding(metaPadding)
//         .if(container.message.isAttachment) { view in
//             view.background {
//                 if container.message.isAttachment {
//                     Capsule().fill(.regularMaterial)
//                 }
//             }
//         }
//     }
//
//     @ViewBuilder
//     var statusView: some View {
//         switch container.message.status {
//         case .pending:
//             ProgressView()
//                 .controlSize(.small)
//
//         case .failed:
//             Image(systemName: "exclamationmark.circle.fill")
//                 .font(.sub1)
//                 .foregroundStyle(Color.Rainbow.red800)
//
//         case .sent:
//             Image(systemName: "paperplane.fill")
//                 .font(.sub1)
//                 .foregroundStyle(metaColor)
//
//         case .delivered:
//             Image(systemName: "checkmark")
//                 .font(.sub1)
//                 .foregroundStyle(metaColor)
//         }
//     }
// }
//
// // MARK: - Avatar
// private extension ConversationScreenViewMessage {
//     var avatarView: some View {
//         SharedAvatarView(
//             iconType: .charCircle(container.config.senderDisplayName),
//             iconSize: .extraSmall
//         )
//         // switch container.model.avatarPhase {
//         // case let .ready(image):
//         //     Image(uiImage: image)
//         //         .resizable()
//         //         .scaledToFill()
//         //         .frame(
//         //             width: SharedListRowIconSize.extraSmall.size,
//         //             height: SharedListRowIconSize.extraSmall.size
//         //         )
//         //         .clipShape(Circle())
//         //
//         // default:
//         //     SharedAvatarView(
//         //         iconType: .charCircle(senderDisplayName),
//         //         iconSize: .extraSmall
//         //     )
//         // }
//     }
// }
//
// // MARK: - Menu
// private extension ConversationScreenViewMessage {
//     @ViewBuilder
//     var menuView: some View {
//         if container.message.status == .failed {
//             Button(L10n.Chat.Message.Actions.retry, systemImage: "paperplane.fill") {
//                 // onRetry(message)
//             }
//         } else {
//             Button(L10n.Chat.Message.Actions.copy, systemImage: "document.on.document") {
//                 // onCopy(message)
//             }
//
//             Button(L10n.Chat.Message.Actions.delete, systemImage: "trash", role: .destructive) {
//                 // onDelete(message)
//             }
//         }
//     }
// }
//
// // MARK: - Derived Values
// private extension ConversationScreenViewMessage {
//     var isOwn: Bool {
//         container.message.direction == .outbound
//     }
//
//     var maxWidth: CGFloat {
//         UIScreen.main.bounds.width * 0.70
//     }
//
//     var metaColor: Color {
//         isOwn ? .Material.Chat.outboundAttr : .Material.Chat.inboundAttr
//     }
//
//     var bubbleBackground: AnyShapeStyle {
//         if isOwn {
//             return AnyShapeStyle(
//                 LinearGradient(
//                     colors: [
//                         Color.Material.Chat.outboundStartGradient,
//                         Color.Material.Chat.outboundEndGradient
//                     ],
//                     startPoint: .top,
//                     endPoint: .bottom
//                 )
//             )
//         }
//
//         return AnyShapeStyle(Color.Material.Chat.inbound)
//     }
//
//     var contentPadding: EdgeInsets {
//         if container.message.isAttachment {
//             return .init()
//         }
//
//         return .init(
//             top: container.config.showsSenderName ? 4 : 8,
//             leading: 10,
//             bottom: 6,
//             trailing: 10
//         )
//     }
//
//     var metaPadding: EdgeInsets {
//         if container.message.isAttachment {
//             return .init(top: 0, leading: 4, bottom: 4, trailing: 4)
//         }
//         return .init(top: 0, leading: 10, bottom: 8, trailing: 10)
//     }
//
//     var lockVisible: Bool {
//         switch container.message.encryption {
//         case .omemoEncrypted, .omemoDecrypted, .omemoNotForThisDevice:
//             return true
//
//         default:
//             return false
//         }
//     }
// }
//
// private struct ConversationMessageBubble: Shape {
//     let isOwn: Bool
//
//     func path(in rect: CGRect) -> Path {
//         Path(
//             UIBezierPath(
//                 roundedRect: rect,
//                 byRoundingCorners: isOwn
//                     ? [.topLeft, .topRight, .bottomLeft]
//                     : [.topLeft, .topRight, .bottomRight],
//                 cornerRadii: .init(
//                     width: UIConstants.defaultCornerRadius,
//                     height: UIConstants.defaultCornerRadius
//                 )
//             ).cgPath
//         )
//     }
// }
