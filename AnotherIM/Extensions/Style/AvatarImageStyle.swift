import CoreGraphics
import Foundation
import SwiftUI
import UIKit

extension SharedStyle.Avatar {
    struct PhotoBackground {
        let light: Color
        let dark: Color

        func color(for colorScheme: ColorScheme) -> Color {
            colorScheme == .dark ? dark : light
        }
    }

    static func photoBackground(for image: UIImage) -> PhotoBackground? {
        guard let source = image.cgImage else { return nil }
        guard let dominant = dominantColor(in: source) else { return nil }

        let lab = lab(from: dominant)
        let chroma = hypot(lab.componentA, lab.componentB)
        let hue = atan2(lab.componentB, lab.componentA)
        let light = rgb(lightness: 96, chroma: chroma * 0.30, hue: hue)
        let dark = rgb(lightness: 19, chroma: min(chroma, 16), hue: hue)

        return PhotoBackground(
            light: Color(red: light.red, green: light.green, blue: light.blue),
            dark: Color(red: dark.red, green: dark.green, blue: dark.blue)
        )
    }
}

private extension SharedStyle.Avatar {
    struct RGB {
        let red: Double
        let green: Double
        let blue: Double

        var isInGamut: Bool {
            (0 ... 1).contains(red) &&
                (0 ... 1).contains(green) &&
                (0 ... 1).contains(blue)
        }

        var clamped: RGB {
            RGB(
                red: min(max(red, 0), 1),
                green: min(max(green, 0), 1),
                blue: min(max(blue, 0), 1)
            )
        }
    }

    struct Lab {
        let lightness: Double
        let componentA: Double
        let componentB: Double
    }

    static func dominantColor(in image: CGImage) -> RGB? {
        let maximumDimension = 32.0
        let scale = min(1, maximumDimension / Double(max(image.width, image.height)))
        let width = max(1, Int((Double(image.width) * scale).rounded()))
        let height = max(1, Int((Double(image.height) * scale).rounded()))
        let bytesPerRow = width * 4

        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }

        context.interpolationQuality = .medium
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))

        guard let data = context.data else { return nil }
        let bytes = data.bindMemory(to: UInt8.self, capacity: height * bytesPerRow)
        var counts = [Int](repeating: 0, count: 4096)
        var redSums = [Int](repeating: 0, count: 4096)
        var greenSums = [Int](repeating: 0, count: 4096)
        var blueSums = [Int](repeating: 0, count: 4096)

        for pixelIndex in 0 ..< width * height {
            let offset = pixelIndex * 4
            let alpha = Int(bytes[offset + 3])

            guard alpha >= 32 else { continue }

            let red = min(255, Int(bytes[offset]) * 255 / alpha)
            let green = min(255, Int(bytes[offset + 1]) * 255 / alpha)
            let blue = min(255, Int(bytes[offset + 2]) * 255 / alpha)
            let bucket = ((red >> 4) << 8) | ((green >> 4) << 4) | (blue >> 4)

            counts[bucket] += 1
            redSums[bucket] += red
            greenSums[bucket] += green
            blueSums[bucket] += blue
        }

        var dominantBucket = 0
        for bucket in counts.indices where counts[bucket] > counts[dominantBucket] {
            dominantBucket = bucket
        }

        let count = counts[dominantBucket]
        guard count > 0 else { return nil }

        return RGB(
            red: Double(redSums[dominantBucket]) / Double(count * 255),
            green: Double(greenSums[dominantBucket]) / Double(count * 255),
            blue: Double(blueSums[dominantBucket]) / Double(count * 255)
        )
    }

    static func lab(from color: RGB) -> Lab {
        let linearRed = linearize(color.red)
        let linearGreen = linearize(color.green)
        let linearBlue = linearize(color.blue)

        let rawX = linearRed * 0.412_456_4 + linearGreen * 0.357_576_1 + linearBlue * 0.180_437_5
        let rawY = linearRed * 0.212_672_9 + linearGreen * 0.715_152_2 + linearBlue * 0.072_175_0
        let rawZ = linearRed * 0.019_333_9 + linearGreen * 0.119_192_0 + linearBlue * 0.950_304_1

        let mappedX = labMap(rawX / 0.950_47)
        let mappedY = labMap(rawY)
        let mappedZ = labMap(rawZ / 1.088_83)

        return Lab(
            lightness: 116 * mappedY - 16,
            componentA: 500 * (mappedX - mappedY),
            componentB: 200 * (mappedY - mappedZ)
        )
    }

    static func rgb(lightness: Double, chroma: Double, hue: Double) -> RGB {
        let target = rawRGB(lightness: lightness, chroma: chroma, hue: hue)
        guard !target.isInGamut else { return target }

        var lowerChroma = 0.0
        var upperChroma = chroma
        var result = rawRGB(lightness: lightness, chroma: 0, hue: hue)

        for _ in 0 ..< 12 {
            let candidateChroma = (lowerChroma + upperChroma) / 2
            let candidate = rawRGB(lightness: lightness, chroma: candidateChroma, hue: hue)

            if candidate.isInGamut {
                lowerChroma = candidateChroma
                result = candidate
            } else {
                upperChroma = candidateChroma
            }
        }

        return result.clamped
    }

    static func rawRGB(lightness: Double, chroma: Double, hue: Double) -> RGB {
        let componentA = chroma * cos(hue)
        let componentB = chroma * sin(hue)
        let mappedY = (lightness + 16) / 116
        let mappedX = mappedY + componentA / 500
        let mappedZ = mappedY - componentB / 200

        let rawX = 0.950_47 * labInverseMap(mappedX)
        let rawY = labInverseMap(mappedY)
        let rawZ = 1.088_83 * labInverseMap(mappedZ)

        let linearRed = rawX * 3.240_454_2 + rawY * -1.537_138_5 + rawZ * -0.498_531_4
        let linearGreen = rawX * -0.969_266_0 + rawY * 1.876_010_8 + rawZ * 0.041_556_0
        let linearBlue = rawX * 0.055_643_4 + rawY * -0.204_025_9 + rawZ * 1.057_225_2

        return RGB(
            red: encode(linearRed),
            green: encode(linearGreen),
            blue: encode(linearBlue)
        )
    }

    static func linearize(_ value: Double) -> Double {
        value <= 0.040_45
            ? value / 12.92
            : pow((value + 0.055) / 1.055, 2.4)
    }

    static func encode(_ value: Double) -> Double {
        value <= 0.003_130_8
            ? value * 12.92
            : 1.055 * pow(value, 1 / 2.4) - 0.055
    }

    static func labMap(_ value: Double) -> Double {
        let epsilon = 216.0 / 24_389.0
        let kappa = 24_389.0 / 27.0

        return value > epsilon
            ? pow(value, 1.0 / 3.0)
            : (kappa * value + 16) / 116
    }

    static func labInverseMap(_ value: Double) -> Double {
        let epsilon = 216.0 / 24_389.0
        let kappa = 24_389.0 / 27.0
        let cubed = value * value * value

        return cubed > epsilon
            ? cubed
            : (116 * value - 16) / kappa
    }
}
