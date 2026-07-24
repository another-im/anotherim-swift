import CoreTransferable
import Foundation
import UniformTypeIdentifiers

struct PhotoAttachmentImport: Transferable {
    let data: Data

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(importedContentType: .image) { data in
            PhotoAttachmentImport(data: data)
        }
        DataRepresentation(importedContentType: .movie) { data in
            PhotoAttachmentImport(data: data)
        }
    }
}
