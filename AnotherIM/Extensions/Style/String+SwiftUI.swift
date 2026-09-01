import SwiftUI

extension String {
    var colorize: Color {
        let colorsArray = [
            SharedStyle.Colors.Sunsetberry.terracotta,
            SharedStyle.Colors.Sunsetberry.apricot,
            SharedStyle.Colors.Sunsetberry.honeygold,
            SharedStyle.Colors.Sunsetberry.sage,
            SharedStyle.Colors.Sunsetberry.teal,
            SharedStyle.Colors.Sunsetberry.steelblue,
            SharedStyle.Colors.Sunsetberry.lavender,
            SharedStyle.Colors.Sunsetberry.orchid,
            SharedStyle.Colors.Sunsetberry.berrypink,
            SharedStyle.Colors.Sunsetberry.rosered
        ]

        let index = colorIndex(for: self)
        return colorsArray[index]
    }

    var avatarGradient: LinearGradient {
        let color = colorize
        let light = color.mix(with: .white, by: 0.08)
        let dark = color.mix(with: .black, by: 0.42)

        return LinearGradient(
            stops: [
                .init(color: light, location: 0),
                .init(color: light, location: 0.42),
                .init(color: dark, location: 1)
            ],
            startPoint: UnitPoint(x: 0.788_675, y: 0),
            endPoint: UnitPoint(x: 0.211_325, y: 1)
        )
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
