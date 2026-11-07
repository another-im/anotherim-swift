import Foundation

/// One field of an XEP-0004 form, as a registration (or a room's settings) asks it.
public struct FormField: Identifiable, Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case fixed, boolean, textMulti, jidMulti, listSingle, listMulti, textPrivate, jidSingle, text, hidden

        public init(_ wire: String) {
            switch wire {
            case "fixed": self = .fixed
            case "boolean": self = .boolean
            case "text-multi": self = .textMulti
            case "jid-multi": self = .jidMulti
            case "list-single": self = .listSingle
            case "list-multi": self = .listMulti
            case "text-private": self = .textPrivate
            case "jid-single": self = .jidSingle
            case "hidden": self = .hidden
            default: self = .text
            }
        }

        public var isMulti: Bool { [.textMulti, .jidMulti, .listMulti].contains(self) }
    }

    public struct Option: Hashable, Sendable {
        public var label: String
        public var value: String

        public init(label: String, value: String) {
            (self.label, self.value) = (label, value)
        }
    }

    public var id: String { variable }
    public var variable: String
    public var kind: Kind
    public var label: String
    public var description: String
    public var required: Bool
    public var values: [String]
    public var options: [Option]
    /// A CAPTCHA picture, once fetched.
    public var media: Data?

    public init(variable: String, kind: Kind, label: String = "", description: String = "", required: Bool = false, values: [String] = [], options: [Option] = [], media: Data? = nil) {
        (self.variable, self.kind, self.label, self.description, self.required, self.values, self.options, self.media) =
            (variable, kind, label, description, required, values, options, media)
    }
}

public struct DataForm: Equatable, Sendable {
    public var title: String
    public var instructions: String
    public var fields: [FormField]

    public init(title: String = "", instructions: String = "", fields: [FormField]) {
        (self.title, self.instructions, self.fields) = (title, instructions, fields)
    }
}
