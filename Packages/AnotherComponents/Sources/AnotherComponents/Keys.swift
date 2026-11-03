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
/// UI's sequence, so two devices show the same picture), selectable and
/// copyable; four groups to a line, or as many as fit (two at the
/// accessibility sizes), never cut or shrunk.
public struct FingerprintView: View {
    let groups: [String]

    public init(_ hex: String) {
        groups = fingerprintGroups(hex)
    }

    private static let tones: [AvatarTone] = [.steel, .crimson, .fern, .plum, .terracotta, .steel, .olive, .crimson]

    public var body: some View {
        ViewThatFits(in: .horizontal) {
            grid(4)
            grid(2)
            grid(1)
        }
        .font(.subheadline.monospaced())
        .textSelection(.enabled)
        .contextMenu {
            Button { PlatformPasteboard.copy(groups.joined()) } label: {
                Label { Text("Copy", bundle: .module) } icon: { Image(systemName: "doc.on.doc") }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: groups.joined(separator: " ")).speechSpellsOutCharacters())
        .accessibilityAction(named: Text("Copy", bundle: .module)) { PlatformPasteboard.copy(groups.joined()) }
    }

    private func grid(_ columns: Int) -> some View {
        Grid(alignment: .leading, horizontalSpacing: Space.medium, verticalSpacing: Space.tight) {
            ForEach(0..<(groups.count + columns - 1) / columns, id: \.self) { row in
                GridRow {
                    ForEach(row * columns..<min(groups.count, (row + 1) * columns), id: \.self) { index in
                        Text(verbatim: groups[index]).foregroundStyle(Self.tones[index % Self.tones.count].ink).fixedSize()
                    }
                }
            }
        }
    }
}
