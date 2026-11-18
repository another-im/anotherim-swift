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
            // Four groups a line; two where a narrow column (the wide
            // window's info panel) or a large text size has no room for four.
            ViewThatFits(in: .horizontal) {
                VStack(spacing: SharedStyle.Spacing.small) {
                    fingerprintRow(0 ..< 4)
                    fingerprintRow(4 ..< 8)
                }
                VStack(alignment: .leading, spacing: SharedStyle.Spacing.small) {
                    ForEach([0 ..< 2, 2 ..< 4, 4 ..< 6, 6 ..< 8], id: \.lowerBound) { range in
                        fingerprintRow(range)
                    }
                }
            }
            .textSelection(.enabled)
        } else if fingerprint.isEmpty {
            Text(String(localized: "Omemo.fingerprint.noKey", defaultValue: "Key not received yet"))
                .font(SharedStyle.Fonts.subheadline)
                .foregroundStyle(SharedStyle.Colors.Text.sub)
        } else {
            Text("Damaged fingerprint")
                .font(SharedStyle.Fonts.subheadline)
                .foregroundStyle(SharedStyle.Colors.Text.sub)
        }
    }

    private func fingerprintRow(_ range: Range<Int>) -> some View {
        HStack(spacing: SharedStyle.Spacing.halfBig) {
            ForEach(range, id: \.self) { index in
                Text(groups[index])
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .frame(maxWidth: .infinity)
                    .font(SharedStyle.Fonts.subheadline.weight(.semibold))
                    .foregroundStyle(SharedStyle.Colors.Fingerprint.colors[index])
            }
        }
    }
}
