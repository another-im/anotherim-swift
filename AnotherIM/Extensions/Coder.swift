import Foundation

typealias JSONObject = [String: Any]
typealias ArrayOfDict = [JSONObject]
typealias ArrayOfString = [String]

extension JSONDecoder {
    static let decoder: JSONDecoder = {
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        return dec
    }()
}

extension JSONEncoder {
    static let encoder: JSONEncoder = {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        return enc
    }()
}

extension Data {
    func decode<T: Decodable>(as _: T.Type) -> T? {
        do {
            let obj = try JSONDecoder.decoder.decode(T.self, from: self)
            return obj
        } catch {
            #if DEBUG
                print(error)
            #endif
            return nil
        }
    }

    var jsonObject: JSONObject? {
        do {
            return try JSONSerialization.jsonObject(with: self, options: [.mutableContainers]) as? JSONObject
        } catch {
            #if DEBUG
                print(error.localizedDescription)
            #endif
            return nil
        }
    }

    var jsonArray: ArrayOfDict? {
        do {
            return try JSONSerialization.jsonObject(with: self, options: [.mutableContainers]) as? ArrayOfDict
        } catch {
            #if DEBUG
                print(error.localizedDescription)
            #endif
            return nil
        }
    }
}

extension Encodable {
    func encode() -> Data? {
        do {
            let obj = try JSONEncoder.encoder.encode(self)
            return obj
        } catch {
            #if DEBUG
                print(error.localizedDescription)
            #endif
            return nil
        }
    }

    var jsonObject: JSONObject? {
        let data = try? JSONEncoder.encoder.encode(self)
        return data?.jsonObject
    }
}

extension Dictionary {
    func decode<T: Decodable>(as _: T.Type) -> T? {
        if let data {
            return data.decode(as: T.self)
        }
        return nil
    }

    var data: Data? {
        if JSONSerialization.isValidJSONObject(self) {
            try? JSONSerialization.data(withJSONObject: self, options: [])
        } else {
            nil
        }
    }

    var prettyPrint: String {
        guard
            let data = try? JSONSerialization.data(withJSONObject: self, options: .prettyPrinted),
            let str = String(data: data, encoding: .utf8) else { return "" }
        return str
    }

    func decode<T: Codable>() -> T? {
        if let data {
            return data.decode(as: T.self)
        }
        return nil
    }
}
