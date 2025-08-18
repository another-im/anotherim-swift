import Foundation

extension Array where Element == UInt32 {
    func toData() -> Data? {
        try? JSONSerialization.data(withJSONObject: self, options: [])
    }

    static func fromData(_ data: Data) -> [UInt32]? {
        (try? JSONSerialization.jsonObject(with: data, options: [])) as? [UInt32]
    }
}
