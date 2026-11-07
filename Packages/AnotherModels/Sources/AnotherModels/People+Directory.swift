import Foundation

/// Someone a people directory found (XEP-0055): their address and name.
public struct PersonHit: Identifiable, Hashable, Sendable {
    public var id: String { jid }
    public var jid: String
    public var name: String

    public init(jid: String, name: String) { (self.jid, self.name) = (jid, name) }
}

/// Someone on another network reached through a gateway: the address to add, and the network's name.
public struct ResolvedAddress: Equatable, Sendable {
    public var jid: String
    public var network: String

    public init(jid: String, network: String) { (self.jid, self.network) = (jid, network) }

    /// A Matrix ID as mod_matrix_gw writes it: `@alice:matrix.org` is
    /// `alice%matrix.org@<gateway>`; nil for anything else (a room's `#…` too).
    public static func matrix(_ text: String, gateway: String) -> String? {
        let text = text.trimmingCharacters(in: .whitespaces)
        guard text.hasPrefix("@"), let colon = text.firstIndex(of: ":") else { return nil }
        let local = text[text.index(after: text.startIndex)..<colon]
        let server = text[text.index(after: colon)...].lowercased()
        let forbidden = Set(" :@/\"&'<>%")
        guard !local.isEmpty, !local.contains(where: forbidden.contains), server.contains("."),
              server.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" || $0 == "." }), !server.hasPrefix("."), !server.hasSuffix(".") else { return nil }
        return "\(local)%\(server)@\(gateway)"
    }
}

/// How one line of text asks a people directory, as anotherim-js asks it.
public enum PeopleDirectory {
    public enum Shape: String, Sendable { case name, phone, code }

    /// 11 digits is a personal code (the Estonian isikukood), 7 to 15 digits
    /// (a leading + allowed) a phone number, anything else a name.
    public static func shape(_ text: String) -> Shape {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        if trimmed.count == 11, trimmed.allSatisfy(\.isASCIIDigit) { return .code }
        let separators = Set(" ().-")
        guard trimmed.allSatisfy({ $0.isASCIIDigit || $0 == "+" || separators.contains($0) }) else { return .name }
        let digits = trimmed.filter(\.isASCIIDigit)
        let plusOK = !trimmed.dropFirst().contains("+")
        return plusOK && (7...15).contains(digits.count) ? .phone : .name
    }

    /// The answers for a directory's form fields: the another.im directory's
    /// (`name`, `phone`, `code`) by the text's shape, a phone as digits; any
    /// other (ejabberd's vjud) its name field with a `*`, so a name's start matches.
    public static func answers(fields: [String], text: String) -> [String: [String]] {
        let query = text.trimmingCharacters(in: .whitespaces)
        if fields.contains(where: { ["name", "phone", "code"].contains($0) }) {
            let shape = shape(query)
            let field = fields.contains(shape.rawValue) ? shape.rawValue : "name"
            let value = shape == .phone && field == "phone" ? (query.hasPrefix("+") ? "+" : "") + query.filter(\.isASCIIDigit) : query
            return [field: [value]]
        }
        let field = ["search", "fn", "FN", "name", "nick", "nickname", "username", "user", "first", "given", "email"].first(where: fields.contains) ?? fields.first
        guard let field else { return [:] }
        return [field: [query.hasSuffix("*") || query.hasPrefix("@") ? query : query + "*"]]
    }
}

private extension Character {
    var isASCIIDigit: Bool { isASCII && isNumber }
}
