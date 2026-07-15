// import SwiftUI
//
// struct CertificateApprovalSheet: View {
//     @Environment(\.router) private var router
//     let challenge: CertificateChallenge
//     let approve: () -> Void
//     let reject: () -> Void
//
//     var body: some View {
//         VStack(alignment: .leading, spacing: UIConstants.Spacing.default) {
//             Text(L10n.Certificate.title)
//                 .font(.head1semibold)
//                 .foregroundStyle(Color.Material.Text.main)
//
//             Text(L10n.Certificate.message)
//                 .font(.body2)
//                 .foregroundStyle(Color.Material.Text.sub)
//                 .fixedSize(horizontal: false, vertical: true)
//
//             VStack(alignment: .leading, spacing: UIConstants.Input.padding) {
//                 row(L10n.Certificate.domain, challenge.domain)
//                 row(L10n.Certificate.port, String(challenge.port))
//                 row(L10n.Certificate.securityMode, securityModeText)
//                 optionalRow(L10n.Certificate.subject, challenge.subjectSummary)
//                 optionalRow(L10n.Certificate.issuer, challenge.issuerSummary)
//
//                 if !challenge.problems.isEmpty {
//                     Text(L10n.Certificate.problems)
//                         .font(.body2semibold)
//                         .foregroundStyle(Color.Material.Text.main)
//
//                     ForEach(challenge.problems, id: \.self) { problem in
//                         Text(problem)
//                             .font(.caption)
//                             .foregroundStyle(Color.Material.Text.sub)
//                             .fixedSize(horizontal: false, vertical: true)
//                     }
//                 }
//
//                 Text(L10n.Certificate.fingerprint)
//                     .font(.body2semibold)
//                     .foregroundStyle(Color.Material.Text.main)
//
//                 Text(challenge.fingerprintSHA256)
//                     .font(.system(.caption, design: .monospaced))
//                     .foregroundStyle(Color.Material.Text.sub)
//                     .textSelection(.enabled)
//                     .fixedSize(horizontal: false, vertical: true)
//             }
//
//             Spacer(minLength: UIConstants.Spacing.default)
//
//             Button {
//                 router.dismissScreen()
//                 approve()
//             } label: {
//                 Text(L10n.Certificate.approveTemporary)
//             }
//             .buttonStyle(PrimaryButtonStyle())
//
//             Button(role: .destructive) {
//                 router.dismissScreen()
//                 reject()
//             } label: {
//                 Text(L10n.Certificate.reject)
//                     .frame(maxWidth: .infinity)
//             }
//         }
//         .padding(UIConstants.Padding.default)
//         .presentationDetents([.medium, .large])
//         .interactiveDismissDisabled()
//     }
//
//     private var securityModeText: String {
//         switch challenge.tlsMode {
//         case .startTLS:
//             L10n.Certificate.Mode.startTls
//         case .directTLS:
//             L10n.Certificate.Mode.directTls
//         }
//     }
//
//     private func optionalRow(_ title: String, _ value: String?) -> some View {
//         Group {
//             if let value, !value.isEmpty {
//                 row(title, value)
//             }
//         }
//     }
//
//     private func row(_ title: String, _ value: String) -> some View {
//         VStack(alignment: .leading, spacing: 2) {
//             Text(title)
//                 .font(.caption)
//                 .foregroundStyle(Color.Material.Text.sub)
//
//             Text(value)
//                 .font(.body2)
//                 .foregroundStyle(Color.Material.Text.main)
//                 .fixedSize(horizontal: false, vertical: true)
//         }
//     }
// }
