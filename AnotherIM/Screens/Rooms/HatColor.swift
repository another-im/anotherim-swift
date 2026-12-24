import CryptoKit
import SwiftUI

/// A hat's colour: its XEP-0392 hue angle drawn in HSLuv, or, with none, the angle of its URI.
enum HatColor {
    /// The colours offered besides Auto.
    static let hues: [Double] = [12, 40, 75, 130, 185, 245, 280, 330]

    /// The angle as the wire may carry it, folded into 0..<360.
    static func angle(_ hue: Double?) -> Double? {
        guard let hue, hue.isFinite else { return nil }
        return (hue.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360)
    }

    /// The hue the room gives the hat, else its URI's.
    static func angle(_ hat: TackyTypes.Hat) -> Double {
        angle(hat.hue) ?? angle(uri: hat.uri)
    }

    /// XEP-0392 5.1, as libtacky's color.tcl: no request for each hat.
    static func angle(uri: String) -> Double {
        let digest = Array(Insecure.SHA1.hash(data: Data(uri.utf8)))
        return Double(Int(digest[1]) << 8 | Int(digest[0])) / 65536 * 360
    }

    static func color(_ angle: Double) -> Color {
        let rgb = hsluv(angle)
        return Color(red: rgb.red, green: rgb.green, blue: rgb.blue)
    }

    /// What a hat's tag over a message lies on: the sender's bubble, or the chat itself under a sticker's row.
    enum Ground {
        case bubble, chat

        /// the words' HSLuv lightness in the light theme and in the dark: 4.5:1 on the tag's fill at every hue
        var lightness: (light: Double, dark: Double) {
            switch self {
            case .bubble: (44, 68)
            case .chat: (40, 68)
            }
        }
    }

    /// The tag's fill: its words' colour at this share.
    static let tagFill = 0.1

    /// The hue as words on a tag; grey without one.
    static func words(_ angle: Double?, on ground: Ground) -> Color {
        let tone = { (lightness: Double) -> UIColor in
            let rgb = hsluv(angle ?? 0, saturation: angle == nil ? 0 : 100, lightness: lightness)
            return UIColor(red: rgb.red, green: rgb.green, blue: rgb.blue, alpha: 1)
        }
        let light = tone(ground.lightness.light), dark = tone(ground.lightness.dark)
        return Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? dark : light })
    }

    /// Three numbers: a matrix row, or a colour.
    struct Row {
        let red: Double, green: Double, blue: Double
    }

    /// XYZ to linear sRGB.
    private static let rows = [
        Row(red: 3.240969941904521, green: -1.537383177570093, blue: -0.498610760293),
        Row(red: -0.96924363628087, green: 1.87596750150772, blue: 0.041555057407175),
        Row(red: 0.055630079696993, green: -0.20397695888897, blue: 1.056971514242878)
    ]
    private static let kappa = 903.2962962
    private static let epsilon = 0.0088564516
    private static let refU = 0.19783000664283
    private static let refV = 0.46831999493879

    private static func maxChroma(lightness: Double, hue: Double) -> Double {
        let hrad = hue / 360 * 2 * .pi
        let cube = pow(lightness + 16, 3) / 1_560_896
        let sub = cube > epsilon ? cube : lightness / kappa
        var best = Double.greatestFiniteMagnitude
        for row in rows {
            for bound in [0.0, 1.0] {
                let top1 = (284_517 * row.red - 94839 * row.blue) * sub
                let top2 = (838_422 * row.blue + 769_860 * row.green + 731_718 * row.red) * lightness * sub - 769_860 * bound * lightness
                let bottom = (632_260 * row.blue - 126_452 * row.green) * sub + 126_452 * bound
                let denom = sin(hrad) - top1 / bottom * cos(hrad)
                guard denom != 0 else { continue }
                let length = top2 / bottom / denom
                if length >= 0, length < best { best = length }
            }
        }
        return best
    }

    /// HSLuv at saturation 100 and lightness 50, XEP-0392's own, as sRGB 0...1.
    static func hsluv(_ hue: Double, saturation: Double = 100, lightness: Double = 50) -> Row {
        let chroma = maxChroma(lightness: lightness, hue: hue) / 100 * saturation
        let hrad = hue / 360 * 2 * .pi
        let varU = cos(hrad) * chroma / (13 * lightness) + refU
        let varV = sin(hrad) * chroma / (13 * lightness) + refV
        let cieY = lightness <= 8 ? lightness / kappa : pow((lightness + 16) / 116, 3)
        let cieX = -(9 * cieY * varU) / ((varU - 4) * varV - varU * varV)
        let cieZ = (9 * cieY - 15 * varV * cieY - varV * cieX) / (3 * varV)
        let channel = { (row: Row) -> Double in
            let linear = row.red * cieX + row.green * cieY + row.blue * cieZ
            let gamma = linear <= 0.0031308 ? 12.92 * linear : 1.055 * pow(linear, 1 / 2.4) - 0.055
            return (min(1, max(0, gamma)) * 255).rounded() / 255
        }
        return Row(red: channel(rows[0]), green: channel(rows[1]), blue: channel(rows[2]))
    }
}
