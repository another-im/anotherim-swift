// import SwiftUI
// import UIKit
//
// struct ChatScreenViewMessage: View {
//     let message: MessageSnapshot
//     let canRetry: Bool
//     let allowsPlaintextFallback: Bool
//     let onRetry: () -> Void
//     let onPlaintextFallback: () -> Void
//
//     var body: some View {
//         HStack(alignment: .bottom, spacing: UIConstants.Spacing.small) {
//             if isOwn {
//                 Spacer(minLength: 48)
//             }
//
//             VStack(alignment: .leading, spacing: 4) {
//                 Text(message.body ?? fallbackText)
//                     .font(.body2)
//                     .foregroundStyle(Color.Material.Text.main)
//                     .multilineTextAlignment(.leading)
//
//                 HStack(spacing: UIConstants.Spacing.small) {
//                     Text(ChatDateFormatting.chatBubbleTimeString(for: message.timestamp.unixTsMilliseconds))
//                         .font(.sub1)
//                         .foregroundStyle(metaColor)
//                         .opacity(0.7)
//
//                     if message.encryption != .none {
//                         Image(systemName: message.encryption == .failed ? "lock.slash" : "lock.fill")
//                             .font(.sub1)
//                             .foregroundStyle(metaColor)
//                     }
//
//                     if isOwn {
//                         deliveryView
//                     }
//                 }
//             }
//             .padding(.horizontal, 12)
//             .padding(.vertical, 8)
//             .background(isOwn ? Color.Material.Text.main : Color.Material.Text.placeholder)
//             .clipShape(RoundedRectangle(cornerRadius: 16))
//             .contextMenu {
//                 if canRetry {
//                     Button(L10n.Chat.Message.Actions.retry, systemImage: "paperplane.fill", action: onRetry)
//                 }
//                 if allowsPlaintextFallback {
//                     Button("Send unencrypted", systemImage: "lock.open", action: onPlaintextFallback)
//                 }
//                 if let body = message.body {
//                     Button(L10n.Chat.Message.Actions.copy, systemImage: "document.on.document") {
//                         UIPasteboard.general.string = body
//                     }
//                 }
//             }
//
//             if !isOwn {
//                 Spacer(minLength: 48)
//             }
//         }
//         .frame(maxWidth: .infinity)
//         .padding(.horizontal, UIConstants.Padding.small)
//         .padding(.vertical, 3)
//     }
//
//     @ViewBuilder
//     private var deliveryView: some View {
//         switch message.delivery {
//         case .pending:
//             ProgressView()
//                 .controlSize(.small)
//
//         case .failed:
//             Image(systemName: "exclamationmark.circle.fill")
//                 .foregroundStyle(Color.Rainbow.red800)
//
//         case .delivered:
//             Image(systemName: "checkmark.circle.fill")
//                 .foregroundStyle(metaColor)
//
//         case .sent, .archived:
//             Image(systemName: "paperplane.fill")
//                 .foregroundStyle(metaColor)
//
//         case .received:
//             EmptyView()
//         }
//     }
//
//     private var isOwn: Bool {
//         message.direction == .outbound
//     }
//
//     private var fallbackText: String {
//         switch message.encryption {
//         case .notForThisDevice:
//             return "Encrypted message was not addressed to this device"
//         case .failed:
//             return "Message decryption failed"
//         default:
//             return "…"
//         }
//     }
//
//     private var metaColor: Color {
//         isOwn ? Color.Material.Chat.outboundAttr : Color.Material.Chat.inboundAttr
//     }
// }
