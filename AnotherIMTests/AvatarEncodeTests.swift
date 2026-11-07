import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import AnotherIM

/// A published avatar is the picture's centre square at 128×128, PNG
/// (`AvatarService.encode`, ImageIO on both platforms).
final class AvatarEncodeTests: XCTestCase {
    func testAWidePictureIsCutToItsCentreSquare() throws {
        // 300×100: red, green, blue thirds; the centre square is all green.
        let thirds = [
            CGColor(red: 1, green: 0, blue: 0, alpha: 1),
            CGColor(red: 0, green: 1, blue: 0, alpha: 1),
            CGColor(red: 0, green: 0, blue: 1, alpha: 1)
        ]
        let source = try XCTUnwrap(Self.png(width: 300, height: 100) { context in
            for (index, color) in thirds.enumerated() {
                context.setFillColor(color)
                context.fill(CGRect(x: index * 100, y: 0, width: 100, height: 100))
            }
        })

        let png = try XCTUnwrap(AvatarService.encode(source, edge: 128))
        let decoded = try XCTUnwrap(CGImageSourceCreateWithData(png as CFData, nil))
        XCTAssertEqual(CGImageSourceGetType(decoded) as String?, UTType.png.identifier)
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(decoded, 0, nil))
        XCTAssertEqual(image.width, 128)
        XCTAssertEqual(image.height, 128)

        let pixels = try XCTUnwrap(Self.rgba(image))
        for (x, y) in [(2, 2), (125, 2), (2, 125), (125, 125), (64, 64)] {
            let offset = (y * 128 + x) * 4
            XCTAssertLessThan(pixels[offset], 20, "red at \(x),\(y)")
            XCTAssertGreaterThan(pixels[offset + 1], 235, "green at \(x),\(y)")
            XCTAssertLessThan(pixels[offset + 2], 20, "blue at \(x),\(y)")
        }
    }

    func testBytesThatAreNotAPictureGiveNothing() {
        XCTAssertNil(AvatarService.encode(Data("not a picture".utf8), edge: 128))
    }

    private static func context(width: Int, height: Int) -> CGContext? {
        CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )
    }

    private static func png(width: Int, height: Int, draw: (CGContext) -> Void) -> Data? {
        guard let context = context(width: width, height: height) else { return nil }
        draw(context)
        guard let image = context.makeImage() else { return nil }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }

    private static func rgba(_ image: CGImage) -> [UInt8]? {
        guard let context = context(width: image.width, height: image.height) else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        guard let data = context.data else { return nil }
        return Array(UnsafeBufferPointer(start: data.assumingMemoryBound(to: UInt8.self), count: image.width * image.height * 4))
    }
}
