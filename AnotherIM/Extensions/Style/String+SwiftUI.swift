import SwiftUI

extension String {
    var colorize: Color {
        let colorsArray = [
            Color.Sunsetberry.terracotta,
            Color.Sunsetberry.apricot,
            Color.Sunsetberry.honeygold,
            Color.Sunsetberry.sage,
            Color.Sunsetberry.teal,
            Color.Sunsetberry.steelblue,
            Color.Sunsetberry.lavender,
            Color.Sunsetberry.orchid,
            Color.Sunsetberry.berrypink,
            Color.Sunsetberry.rosered
        ]

        let index = colorIndex(for: self)
        return colorsArray[index]
    }

    private func colorIndex(for string: String, count: Int = 10) -> Int {
        var hash: UInt64 = 14_695_981_039_346_656_037

        for byte in string.utf8 {
            hash ^= UInt64(byte)
            hash &*= 1_099_511_628_211
        }

        return Int(hash % UInt64(count))
    }
}
