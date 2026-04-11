import SwiftUI

struct AttachmentSquareImageView: View {
    let imageData: Data?

    @State private var image: UIImage?

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: UIConstants.defaultCornerRadius)
                .fill(Color.Material.Elements.inactive)

            if let image {
                Image(uiImage: image)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFill()
            }
        }
        .frame(width: placeholderWitdh, height: placeholderWitdh)
        .clipShape(
            RoundedRectangle(cornerRadius: UIConstants.defaultCornerRadius)
        )
        .task(id: imageData) {
            image = imageData.flatMap(UIImage.init(data:))
        }
    }

    private var placeholderWitdh: Double {
        UIScreen.main.bounds.width * 0.75
    }
}

struct AttachmentPreviewImageView: View {
    let imageData: Data

    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                ZoomableImageView(image: image)
            } else {
                ProgressView()
            }
        }
        .task(id: imageData) {
            image = UIImage(data: imageData)
        }
    }
}
