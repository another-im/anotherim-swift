import SwiftUI

struct SharedOMEMOFingerprintView: View {
    let fingerprint: String

    private var groups: [String] {
        stride(from: 0, to: fingerprint.count, by: 8).map { offset in
            let start = fingerprint.index(fingerprint.startIndex, offsetBy: offset)
            let end = fingerprint.index(start, offsetBy: 8)
            return String(fingerprint[start ..< end]).uppercased()
        }
    }

    var body: some View {
        if fingerprint.count == 64, fingerprint.allSatisfy(\.isHexDigit) {
            VStack(spacing: UIConstants.Spacing.halfBig) {
                fingerprintRow(0 ..< 4)
                fingerprintRow(4 ..< 8)
            }
            .textSelection(.enabled)
        } else {
            Text("Damaged fingerprint")
                .font(.body3)
                .foregroundStyle(Color.Material.Text.sub)
        }
    }

    private func fingerprintRow(_ range: Range<Int>) -> some View {
        HStack(spacing: UIConstants.Spacing.halfBig) {
            ForEach(range, id: \.self) { index in
                Text(groups[index])
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .frame(maxWidth: .infinity)
                    .font(.body3semibold)
                    .foregroundStyle(groups[index].colorize)
            }
        }
    }
}
