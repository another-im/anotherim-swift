import Foundation

extension String {
    /// without controls, bidi marks, embeddings and overrides or zero-width spaces, which can hide or turn
    /// around what a name says; tab and newline stay, joiners stay for emoji and scripts
    var withoutInvisibleControls: String {
        guard unicodeScalars.contains(where: \.isInvisibleControl) else { return self }
        return String(String.UnicodeScalarView(unicodeScalars.filter { !$0.isInvisibleControl }))
    }
}

extension Unicode.Scalar {
    private static let invisibleControls: [ClosedRange<UInt32>] = [
        0x00 ... 0x08, 0x0B ... 0x1F, 0x7F ... 0x9F, 0x061C ... 0x061C, 0x200B ... 0x200B, 0x200E ... 0x200F,
        0x202A ... 0x202E, 0x2060 ... 0x2060, 0x2066 ... 0x2069, 0xFEFF ... 0xFEFF
    ]

    var isInvisibleControl: Bool {
        Self.invisibleControls.contains { $0.contains(value) }
    }
}
