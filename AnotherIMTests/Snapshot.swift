import SwiftUI
import UIKit
import XCTest

// Screens drawn and compared with their pictures in `__Snapshots__/` beside
// the test file, without a library. ImageRenderer draws no List or text
// field (UIKit underneath), so the view goes in a window and the window is
// drawn. A picture belongs to one simulator (the size, the iOS, the
// language): @26. A missing one is recorded and the test fails once; a
// mismatch leaves `<name>.failed.png` beside it to look at.

/// Pixels whose channels differ by more than this count as changed.
private let channelTolerance = 8

@MainActor
func assertSnapshot(
    _ view: some View,
    named name: String,
    size: CGSize = CGSize(width: 393, height: 852),
    dark: Bool = false,
    changedPixels tolerance: Double = 0.002,
    file: StaticString = #filePath,
    line: UInt = #line
) {
    let image = draw(view, size: size, dark: dark)
    let directory = URL(fileURLWithPath: "\(file)").deletingLastPathComponent().appendingPathComponent("__Snapshots__")
    let reference = directory.appendingPathComponent("\(name).png")
    let failed = directory.appendingPathComponent("\(name).failed.png")
    guard let png = image.pngData() else { return XCTFail("the view drew nothing", file: file, line: line) }

    guard let expected = UIImage(contentsOfFile: reference.path) else {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? png.write(to: reference)
        return XCTFail("recorded \(name).png: check it and run again", file: file, line: line)
    }
    let changed = changedFraction(image, expected)
    if changed > tolerance {
        try? png.write(to: failed)
        XCTFail("\(name): \(String(format: "%.2f", changed * 100))% of the pixels changed, see \(name).failed.png", file: file, line: line)
    } else {
        try? FileManager.default.removeItem(at: failed)
    }
}

@MainActor
private func draw(_ view: some View, size: CGSize, dark: Bool) -> UIImage {
    let host = UIHostingController(rootView: view)
    // A window draws only in a scene: the test host's.
    let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
    let window = scene.map(UIWindow.init(windowScene:)) ?? UIWindow()
    window.frame = CGRect(origin: .zero, size: size)
    window.overrideUserInterfaceStyle = dark ? .dark : .light
    window.rootViewController = host
    window.isHidden = false
    host.view.frame = window.bounds
    host.view.layoutIfNeeded()
    // A turn for the lists to load and the first `.task`s to run.
    RunLoop.main.run(until: Date().addingTimeInterval(0.5))
    let format = UIGraphicsImageRendererFormat()
    format.scale = 2
    let image = UIGraphicsImageRenderer(size: size, format: format).image { _ in
        window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
    }
    window.isHidden = true
    return image
}

/// The share of pixels that differ; 1 when the sizes do.
private func changedFraction(_ lhs: UIImage, _ rhs: UIImage) -> Double {
    guard let left = rgba(lhs), let right = rgba(rhs), left.width == right.width, left.height == right.height else { return 1 }
    var changed = 0
    for pixel in 0 ..< left.width * left.height {
        let offset = pixel * 4
        for channel in 0 ..< 4 where abs(Int(left.bytes[offset + channel]) - Int(right.bytes[offset + channel])) > channelTolerance {
            changed += 1
            break
        }
    }
    return Double(changed) / Double(left.width * left.height)
}

private func rgba(_ image: UIImage) -> (bytes: [UInt8], width: Int, height: Int)? {
    guard let cgImage = image.cgImage else { return nil }
    let width = cgImage.width
    let height = cgImage.height
    var bytes = [UInt8](repeating: 0, count: width * height * 4)
    let drawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
        guard let context = CGContext(
            data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return false }
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
        return true
    }
    return drawn ? (bytes, width, height) : nil
}
