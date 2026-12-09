import CoreImage
import CoreImage.CIFilterBuiltins
import UIKit

/// CoreImage's `CIQRCodeGenerator`, scaled with nearest-neighbour sampling
/// so every module stays a crisp square.
enum QRCodeImage {
    static func make(_ text: String, modulePixels: CGFloat = 10) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        let scaled = output
            .samplingNearest()
            .transformed(by: CGAffineTransform(scaleX: modulePixels, y: modulePixels))
        let context = CIContext(options: [.useSoftwareRenderer: false])
        guard let cgImage = context.createCGImage(scaled, from: scaled.extent) else { return nil }
        return UIImage(cgImage: cgImage)
    }
}
