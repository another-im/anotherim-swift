import SwiftUI

struct CertificateApprovalSheet: View {
    let challenge: CertificateChallenge
    let approve: () -> Void
    let reject: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: SharedStyle.Spacing.default) {
            Text(.certificateTitle)
                .font(SharedStyle.Fonts.head1semibold)
                .foregroundStyle(SharedStyle.Colors.Text.main)

            Text(.certificateMessage)
                .font(SharedStyle.Fonts.body2)
                .foregroundStyle(SharedStyle.Colors.Text.sub)
                .fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: SharedStyle.Input.padding) {
                row(String(localized: .certificateDomain), challenge.domain)
                row(String(localized: .certificatePort), String(challenge.port))
                row(String(localized: .certificateSecurityMode), securityModeText)
                optionalRow(String(localized: .certificateSubject), challenge.subjectSummary)
                optionalRow(String(localized: .certificateIssuer), challenge.issuerSummary)

                if !challenge.problems.isEmpty {
                    Text(.certificateProblems)
                        .font(SharedStyle.Fonts.body2semibold)
                        .foregroundStyle(SharedStyle.Colors.Text.main)

                    ForEach(challenge.problems, id: \.self) { problem in
                        Text(problem)
                            .font(.caption)
                            .foregroundStyle(SharedStyle.Colors.Text.sub)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                Text(.certificateFingerprint)
                    .font(SharedStyle.Fonts.body2semibold)
                    .foregroundStyle(SharedStyle.Colors.Text.main)

                Text(challenge.fingerprintSHA256)
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: SharedStyle.Spacing.default)

            Button {
                approve()
            } label: {
                Text(.certificateApproveTemporary)
            }
            .buttonStyle(PrimaryButtonStyle())

            Button(role: .destructive) {
                reject()
            } label: {
                Text(.certificateReject)
                    .frame(maxWidth: .infinity)
            }
        }
        .padding(SharedStyle.Padding.default)
        .presentationDetents([.medium, .large])
        .interactiveDismissDisabled()
    }

    private var securityModeText: String {
        switch challenge.tlsMode {
        case .startTLS:
            String(localized: .certificateModeStartTls)

        case .directTLS:
            String(localized: .certificateModeDirectTls)
        }
    }

    private func optionalRow(_ title: String, _ value: String?) -> some View {
        Group {
            if let value, !value.isEmpty {
                row(title, value)
            }
        }
    }

    private func row(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption)
                .foregroundStyle(SharedStyle.Colors.Text.sub)

            Text(value)
                .font(SharedStyle.Fonts.body2)
                .foregroundStyle(SharedStyle.Colors.Text.main)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
