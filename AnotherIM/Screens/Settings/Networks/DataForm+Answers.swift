import UIKit

extension DataForm {
    /// The answers as a filled form takes them: one string for a single-valued field, a list for a multi one.
    func wireValues(_ values: [String: [String]]) -> [String: JSONValue] {
        var out: [String: JSONValue] = [:]
        for field in fields where !field.variable.isEmpty && field.type != "fixed" && !field.isHidden {
            let given = values[field.variable] ?? field.values
            out[field.variable] = field.isMulti ? .array(given.map(JSONValue.string)) : .string(given.first ?? "")
        }
        return out
    }

    /// Every required field answered; a required boolean only when ticked.
    func isComplete(_ values: [String: [String]]) -> Bool {
        fields.allSatisfy { field in
            guard field.required, !field.isHidden, field.type != "fixed" else { return true }
            let given = values[field.variable] ?? field.values
            if field.isBoolean { return ["1", "true"].contains(given.first ?? "") }
            return given.contains { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        }
    }

    /// The pictures its fields name (a QR code), by cid, from media keyed by field var.
    ///
    /// The bytes are a gateway's, so they go through `PeerImageDecoder`: the
    /// header read first and a picture declaring too many pixels refused, as
    /// registration's CAPTCHA is. Called from a sheet's body, which every
    /// typed letter draws again: each picture is decoded once (`decoded`).
    func images(_ media: [String: Data]) -> [String: UIImage] {
        var out: [String: UIImage] = [:]
        for field in fields where !field.mediaCID.isEmpty {
            guard let data = media[field.variable] else { continue }
            let key = data as NSData
            if let image = DataFormImages.decoded.object(forKey: key) {
                out[field.mediaCID] = image
            } else if let image = PeerImageDecoder.image(from: data, maxPixelSize: 600, limit: .small) {
                DataFormImages.decoded.setObject(image, forKey: key)
                out[field.mediaCID] = image
            }
        }
        return out
    }
}

/// A form's pictures, decoded, by their bytes; a handful at most (NSCache is thread-safe).
private enum DataFormImages {
    nonisolated(unsafe) static let decoded: NSCache<NSData, UIImage> = {
        let cache = NSCache<NSData, UIImage>()
        cache.countLimit = 16
        return cache
    }()
}
