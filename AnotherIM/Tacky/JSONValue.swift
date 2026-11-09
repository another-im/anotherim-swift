import Foundation

/// One JSON value, as a frame carries it.
///
/// The protocol between the app and the backend is JSON and nothing else
/// (TACKY-MIGRATION.md §2), so every argument the app sends and every reply
/// or event it reads is one of these. Numbers are `Double` on the wire; the
/// accessors below read them back as the integer they were, and read the
/// three spellings of a boolean the backend uses (`true`, `1`, `"1"`: only
/// the fields in tackywire's typed table arrive as real booleans, every
/// other field is a string).
enum JSONValue: Equatable, Sendable, Hashable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])
}

// MARK: - Literals
extension JSONValue: ExpressibleByStringLiteral, ExpressibleByIntegerLiteral, ExpressibleByBooleanLiteral,
    ExpressibleByFloatLiteral, ExpressibleByArrayLiteral, ExpressibleByDictionaryLiteral {
    init(stringLiteral value: String) { self = .string(value) }
    init(integerLiteral value: Int) { self = .number(Double(value)) }
    init(booleanLiteral value: Bool) { self = .bool(value) }
    init(floatLiteral value: Double) { self = .number(value) }
    init(arrayLiteral elements: JSONValue...) { self = .array(elements) }
    init(dictionaryLiteral elements: (String, JSONValue)...) {
        self = .object(Dictionary(elements, uniquingKeysWith: { _, last in last }))
    }

    init(_ value: String) { self = .string(value) }
    init(_ value: Int) { self = .number(Double(value)) }
    init(_ value: Int64) { self = .number(Double(value)) }
    init(_ value: UInt64) { self = .number(Double(value)) }
    init(_ value: Double) { self = .number(value) }
    init(_ value: Bool) { self = .bool(value) }
    init(_ values: [String]) { self = .array(values.map(JSONValue.string)) }
    init(_ values: [String: String]) { self = .object(values.mapValues(JSONValue.string)) }
}

// MARK: - Accessors
extension JSONValue {
    var isNull: Bool {
        if case .null = self { return true }
        return false
    }

    /// The string, or a number/bool spelled out; `nil` for null, arrays and objects.
    var string: String? {
        switch self {
        case .string(let value): return value
        case .number(let value): return Self.format(value)
        case .bool(let value): return value ? "1" : "0"
        default: return nil
        }
    }

    /// The string, `""` for anything that is not one (what a bare field reads as).
    var stringValue: String {
        string ?? ""
    }

    var double: Double? {
        switch self {
        case .number(let value): return value
        case .string(let value): return Double(value.trimmingCharacters(in: .whitespaces))
        case .bool(let value): return value ? 1 : 0
        default: return nil
        }
    }

    var int: Int? {
        switch self {
        case .number(let value):
            guard value.isFinite, value.magnitude < 9.007_199_254_740_992e15 else { return nil }
            return Int(value)

        case .string(let value):
            let trimmed = value.trimmingCharacters(in: .whitespaces)
            if let parsed = Int(trimmed) { return parsed }
            // Out of range a conversion traps, and a number can come from a
            // peer (a file share's size): one too big is none.
            if let parsed = Double(trimmed), parsed.isFinite, parsed.magnitude < 0x1p63 { return Int(parsed) }
            return nil

        case .bool(let value): return value ? 1 : 0
        default: return nil
        }
    }

    var int64: Int64? {
        switch self {
        case .number(let value):
            // Out of range a conversion traps, and a number can come from a
            // peer (a file share's `size`, which libtacky checks only for
            // digits): one too big is none.
            guard value.isFinite, value.magnitude < 0x1p63 else { return nil }
            return Int64(value)

        case .string(let value):
            let trimmed = value.trimmingCharacters(in: .whitespaces)
            if let parsed = Int64(trimmed) { return parsed }
            if let parsed = Double(trimmed), parsed.isFinite, parsed.magnitude < 0x1p63 { return Int64(parsed) }
            return nil

        case .bool(let value): return value ? 1 : 0
        default: return nil
        }
    }

    var intValue: Int {
        int ?? 0
    }

    var int64Value: Int64 {
        int64 ?? 0
    }

    /// `true`, `1`, `"1"`, `"true"`, `"yes"`, `"on"` read as true; everything else as false.
    var bool: Bool? {
        switch self {
        case .bool(let value): return value
        case .number(let value): return value != 0

        case .string(let value):
            switch value.lowercased() {
            case "1", "true", "yes", "on": return true
            case "", "0", "false", "no", "off": return false
            default: return nil
            }

        case .null: return false
        default: return nil
        }
    }

    var boolValue: Bool {
        bool ?? false
    }

    var array: [JSONValue]? {
        if case .array(let values) = self { return values }
        return nil
    }

    var arrayValue: [JSONValue] {
        array ?? []
    }

    var object: [String: JSONValue]? {
        if case .object(let values) = self { return values }
        return nil
    }

    var objectValue: [String: JSONValue] {
        object ?? [:]
    }

    /// The strings of an array (`list` on the wire); a scalar reads as one entry.
    var stringArray: [String] {
        switch self {
        case .array(let values): return values.compactMap(\.string)
        case .null: return []
        default: return string.map { [$0] } ?? []
        }
    }

    subscript(key: String) -> JSONValue {
        guard case .object(let values) = self else { return .null }
        return values[key] ?? .null
    }

    subscript(index: Int) -> JSONValue {
        guard case .array(let values) = self, values.indices.contains(index) else { return .null }
        return values[index]
    }

    /// Base64 the backend sent (`base64` in the typed table) as bytes.
    var base64Data: Data? {
        guard let text = string else { return nil }
        return Data(base64Encoded: text, options: .ignoreUnknownCharacters)
    }

    private static func format(_ value: Double) -> String {
        if value.isFinite, value == value.rounded(), value.magnitude < 1e18 {
            return String(Int64(value))
        }
        return String(value)
    }
}

// MARK: - Serialisation
extension JSONValue {
    enum ParseError: Error, Equatable {
        case notJSON
        case notUTF8
    }

    /// Parse one frame or document.
    static func parse(_ text: String) throws -> JSONValue {
        guard let data = text.data(using: .utf8) else { throw ParseError.notUTF8 }
        return try parse(data)
    }

    static func parse(_ data: Data) throws -> JSONValue {
        let object = try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
        return try fromFoundation(object)
    }

    static func fromFoundation(_ object: Any) throws -> JSONValue {
        switch object {
        case is NSNull:
            return .null

        case let number as NSNumber:
            // A JSON boolean decodes to an NSNumber whose objCType is "c".
            if CFGetTypeID(number) == CFBooleanGetTypeID() {
                return .bool(number.boolValue)
            }
            return .number(number.doubleValue)

        case let text as String:
            return .string(text)

        case let list as [Any]:
            return .array(try list.map(fromFoundation))

        case let dict as [String: Any]:
            var out: [String: JSONValue] = [:]
            out.reserveCapacity(dict.count)
            for (key, value) in dict {
                out[key] = try fromFoundation(value)
            }
            return .object(out)

        default:
            throw ParseError.notJSON
        }
    }

    var foundationObject: Any {
        switch self {
        case .null: return NSNull()
        case .bool(let value): return NSNumber(value: value)

        case .number(let value):
            if value.isFinite, value == value.rounded(), value.magnitude < 9.2e18 {
                return NSNumber(value: Int64(value))
            }
            return NSNumber(value: value)

        case .string(let value): return value
        case .array(let values): return values.map(\.foundationObject)
        case .object(let values): return values.mapValues(\.foundationObject)
        }
    }

    /// Compact JSON text, keys in a stable order.
    func serialized() -> String {
        var out = ""
        write(into: &out)
        return out
    }

    private func write(into out: inout String) {
        switch self {
        case .null:
            out += "null"

        case .bool(let value):
            out += value ? "true" : "false"

        case .number(let value):
            out += Self.format(value)

        case .string(let value):
            Self.writeString(value, into: &out)

        case .array(let values):
            out += "["
            for (index, value) in values.enumerated() {
                if index > 0 { out += "," }
                value.write(into: &out)
            }
            out += "]"

        case .object(let values):
            out += "{"
            for (index, key) in values.keys.sorted().enumerated() {
                if index > 0 { out += "," }
                Self.writeString(key, into: &out)
                out += ":"
                values[key]?.write(into: &out)
            }
            out += "}"
        }
    }

    private static func writeString(_ value: String, into out: inout String) {
        out += "\""
        for scalar in value.unicodeScalars {
            switch scalar {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            case "\u{08}": out += "\\b"
            case "\u{0C}": out += "\\f"

            default:
                if scalar.value < 0x20 {
                    out += String(format: "\\u%04x", scalar.value)
                } else {
                    out.unicodeScalars.append(scalar)
                }
            }
        }
        out += "\""
    }
}

// MARK: - Codable bridge
extension JSONValue: Codable {
    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Double.self) {
            self = .number(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([JSONValue].self) {
            self = .array(value)
        } else if let value = try? container.decode([String: JSONValue].self) {
            self = .object(value)
        } else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "not a JSON value")
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null: try container.encodeNil()
        case .bool(let value): try container.encode(value)
        case .number(let value): try container.encode(value)
        case .string(let value): try container.encode(value)
        case .array(let values): try container.encode(values)
        case .object(let values): try container.encode(values)
        }
    }
}

// MARK: - Argument building
/// The arguments of one frame. Values that are `nil` are left out, which is
/// how "keep whatever the backend has" is said on the wire.
typealias TackyArgs = [String: JSONValue]

extension Dictionary where Key == String, Value == JSONValue {
    /// A dictionary without the entries whose value is `nil`.
    static func compact(_ pairs: [(String, JSONValue?)]) -> TackyArgs {
        var out: TackyArgs = [:]
        for (key, value) in pairs {
            if let value { out[key] = value }
        }
        return out
    }
}
