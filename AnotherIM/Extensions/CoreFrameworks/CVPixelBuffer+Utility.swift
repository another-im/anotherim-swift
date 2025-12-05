import UIKit.UIImage
import CoreVideo.CVPixelBuffer
import CoreImage.CIImage

extension CVPixelBuffer {
    func jpegData(context: CIContext, compressionQuality: CGFloat = 1) -> Data? {
        let ciImage = CIImage(cvPixelBuffer: self)

        guard let cgImage = context.createCGImage(ciImage, from: ciImage.extent) else {
            return nil
        }

        let uiImage = UIImage(cgImage: cgImage)

        return uiImage.jpegData(compressionQuality: compressionQuality)
    }
}
