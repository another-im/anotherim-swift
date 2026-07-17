// import SwiftUI
//
// struct ChatScreenSecurityStatusView: View {
//     let snapshot: OMEMODialogSnapshot?
//     let isSynchronizing: Bool
//     let action: () -> Void
//
//     var body: some View {
//         Button(action: action) {
//             HStack(spacing: UIConstants.Spacing.small) {
//                 if isSynchronizing {
//                     ProgressView()
//                         .controlSize(.small)
//                 } else {
//                     Image(systemName: iconName)
//                         .font(.body3)
//                 }
//
//                 Text(text)
//                     .font(.body3)
//                     .frame(maxWidth: .infinity, alignment: .leading)
//
//                 Image(systemName: "chevron.right")
//                     .font(.sub1)
//             }
//             .foregroundStyle(Color.Material.Shape.black)
//             .padding(.horizontal, UIConstants.Padding.default)
//             .padding(.vertical, UIConstants.Padding.medium)
//             .background(color.opacity(0.3))
//         }
//         .buttonStyle(.plain)
//     }
//
//     private var iconName: String {
//         guard let snapshot else { return "arrow.circlepath" }
//         switch snapshot.status {
//         case .readyOMEMO1, .readyOMEMO2:
//             return "lock.fill"
//         case .disabled:
//             return "lock.open"
//         case .untrustedIdentity:
//             return "lock.trianglebadge.exclamationmark"
//         case .failed, .noDevices, .requiredUnavailable:
//             return "lock.slash"
//         case .discoveringDevices, .fetchingBundles:
//             return "arrow.circlepath"
//         }
//     }
//
//     private var text: String {
//         if isSynchronizing {
//             return "Establishing encrypted session…"
//         }
//         guard let snapshot else {
//             return "Encryption state is loading…"
//         }
//
//         switch snapshot.status {
//         case .readyOMEMO1:
//             return "Encrypted with OMEMO 1"
//         case .readyOMEMO2:
//             return "Encrypted with OMEMO 2"
//         case .disabled:
//             return snapshot.effectivePolicy == .plaintext
//                 ? "Encryption disabled for this chat"
//                 : "Encryption disabled"
//         case .discoveringDevices:
//             return "Discovering devices…"
//         case .fetchingBundles:
//             return "Fetching encryption keys…"
//         case .noDevices:
//             return "No encryption-capable devices"
//         case .untrustedIdentity:
//             return "Review encryption keys"
//         case .requiredUnavailable:
//             return "Encrypted session is unavailable"
//         case .failed:
//             return snapshot.lastError ?? "Encryption setup failed"
//         }
//     }
//
//     private var color: Color {
//         guard let snapshot else { return Color.Rainbow.yellowDark500 }
//         switch snapshot.status {
//         case .readyOMEMO1, .readyOMEMO2:
//             return Color.Rainbow.greenDark500
//         case .discoveringDevices, .fetchingBundles:
//             return Color.Rainbow.yellowDark500
//         case .untrustedIdentity:
//             return Color.Rainbow.orangeDark800
//         case .disabled, .noDevices, .requiredUnavailable, .failed:
//             return Color.Rainbow.red800
//         }
//     }
// }
