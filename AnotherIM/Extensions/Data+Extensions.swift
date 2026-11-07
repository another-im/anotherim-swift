import Foundation
import Security

extension Data {
    enum DataGenerationError: Error {
        case randomGenerationFailed(Int32)
    }

    var lowerHexString: String {
        map { String(format: "%02x", $0) }.joined()
    }

    static func randomBytes(count: Int) throws -> Data {
        var bytes = [UInt8](repeating: 0, count: count)
        let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)

        guard status == errSecSuccess else {
            throw DataGenerationError.randomGenerationFailed(status)
        }

        return Data(bytes)
    }
}
