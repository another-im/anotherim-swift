import AnotherDesign
import AnotherFormat
import CoreImage.CIFilterBuiltins
import SwiftUI

/// A QR code for a string: an address, a device link, an invite, keys.
public struct QRCodeView: View {
    let image: CGImage?

    public init(_ text: String) {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        image = filter.outputImage.flatMap { CIContext().createCGImage($0, from: $0.extent) }
    }

    public var body: some View {
        if let image {
            Image(decorative: image, scale: 1)
                .interpolation(.none)
                .resizable()
                .scaledToFit()
                .padding(Space.medium)
                .background(.white, in: .rect(cornerRadius: 12))
        }
    }
}

/// A key's fingerprint in groups of eight, each in its own colour (the old
/// UI's sequence, so two devices show the same picture), selectable.
public struct FingerprintView: View {
    let groups: [String]

    public init(_ hex: String) {
        groups = fingerprintGroups(hex)
    }

    private static let tones: [AvatarTone] = [.steel, .crimson, .fern, .plum, .terracotta, .steel, .olive, .crimson]

    public var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Space.small), count: 4), alignment: .leading, spacing: Space.tight) {
            ForEach(Array(groups.enumerated()), id: \.offset) { index, group in
                Text(verbatim: group).foregroundStyle(Self.tones[index % Self.tones.count].ink)
            }
        }
        .font(.subheadline.monospaced())
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .textSelection(.enabled)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: groups.joined(separator: " ")))
    }
}
