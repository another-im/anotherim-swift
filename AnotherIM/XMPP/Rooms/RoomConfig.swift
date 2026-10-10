import Foundation

/// The two kinds of room the "New group" sheet makes (GROUPCHATS-SPEC.md §3.1).
enum RoomPreset: String, CaseIterable, Sendable {
    /// Members-only and non-anonymous, so OMEMO can be used; persistent, not listed.
    case privateGroup
    /// Anyone may join and read; listed, moderated, real JIDs for moderators only.
    case publicChannel

    /// The `muc#roomconfig_*` answers, values as the form takes them ("1"/"0" for a boolean).
    func values(name: String, description: String, password: String?) -> [String: [String]] {
        var out: [String: [String]] = [
            "muc#roomconfig_roomname": [name],
            "muc#roomconfig_roomdesc": [description],
            "muc#roomconfig_persistentroom": ["1"],
            "muc#roomconfig_enablearchiving": ["1"],
            "muc#roomconfig_changesubject": ["0"],
            "mam": ["1"]
        ]
        switch self {
        case .privateGroup:
            out["muc#roomconfig_membersonly"] = ["1"]
            out["muc#roomconfig_whois"] = ["anyone"]
            out["muc#roomconfig_publicroom"] = ["0"]
            out["muc#roomconfig_moderatedroom"] = ["0"]
            out["muc#roomconfig_allowinvites"] = ["0"]

        case .publicChannel:
            out["muc#roomconfig_membersonly"] = ["0"]
            out["muc#roomconfig_whois"] = ["moderators"]
            out["muc#roomconfig_publicroom"] = ["1"]
            out["muc#roomconfig_moderatedroom"] = ["1"]
            out["muc#roomconfig_allowinvites"] = ["1"]
        }
        let secret = password?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        out["muc#roomconfig_passwordprotectedroom"] = [secret.isEmpty ? "0" : "1"]
        if !secret.isEmpty {
            out["muc#roomconfig_roomsecret"] = [secret]
        }
        return out
    }

    /// Whether a room made this way can carry OMEMO.
    var supportsEncryption: Bool {
        self == .privateGroup
    }
}

/// Filling in a room's owner form (`muc get_config` → `muc set_config`), as
/// libtacky's `forms::apply` does: the answers go into the fields the form
/// has, a boolean as 1 or 0, a multi-valued field as a list; fields the form
/// lacks are skipped (and reported), and the whole form goes back marked
/// `submit` so hidden ones (FORM_TYPE) round-trip.
enum RoomConfigForm {
    struct Submission: Equatable, Sendable {
        /// The `form` argument of `muc set_config`.
        let form: TackyArgs
        /// The answers no field of the form takes.
        let skipped: [String]
    }

    static func submission(from form: DataForm, values: [String: [String]]) -> Submission {
        let rawFields = form.raw["fields"].arrayValue
        var known = Set<String>()
        var fields: [JSONValue] = []
        for (index, raw) in rawFields.enumerated() {
            var field = raw.objectValue
            let parsed = index < form.fields.count ? form.fields[index] : DataFormField(raw)
            let variable = parsed.variable
            if !variable.isEmpty { known.insert(variable) }
            if let answer = values[variable], !variable.isEmpty {
                let normalized = parsed.isBoolean ? answer.prefix(1).map(booleanWord) : (parsed.isMulti ? answer : Array(answer.prefix(1)))
                field["value"] = .array(normalized.map(JSONValue.string))
            }
            fields.append(.object(field))
        }
        var out = form.raw.objectValue
        out["type"] = .string("submit")
        out["fields"] = .array(fields)
        let skipped = values.keys.filter { !known.contains($0) }.sorted()
        return Submission(form: out, skipped: skipped)
    }

    static func booleanWord(_ value: String) -> String {
        ["1", "true", "yes", "on"].contains(value.lowercased()) ? "1" : "0"
    }

    /// The current value of a field, `nil` when the form has no such field.
    static func value(_ form: DataForm, _ variable: String) -> [String]? {
        form.fields.first { $0.variable == variable }?.values
    }
}

/// The owner's settings as the "Edit group" screen shows them: the
/// human-sized subset of `muc#roomconfig`, each `nil` where the server's form
/// has no such field (and the row is hidden).
struct RoomSettings: Equatable, Sendable {
    var name: String?
    var description: String?
    var membersOnly: Bool?
    var publicRoom: Bool?
    /// `moderators` or `anyone`: who sees the occupants' real JIDs.
    var whois: String?
    var moderated: Bool?
    var allowInvites: Bool?
    var changeSubject: Bool?
    var persistent: Bool?
    var passwordProtected: Bool?
    var password: String?

    static var fieldNames: [WritableKeyPath<RoomSettings, String?>: String] { [
        \.name: "muc#roomconfig_roomname",
        \.description: "muc#roomconfig_roomdesc",
        \.whois: "muc#roomconfig_whois",
        \.password: "muc#roomconfig_roomsecret"
    ] }

    static var flagNames: [WritableKeyPath<RoomSettings, Bool?>: String] { [
        \.membersOnly: "muc#roomconfig_membersonly",
        \.publicRoom: "muc#roomconfig_publicroom",
        \.moderated: "muc#roomconfig_moderatedroom",
        \.allowInvites: "muc#roomconfig_allowinvites",
        \.changeSubject: "muc#roomconfig_changesubject",
        \.persistent: "muc#roomconfig_persistentroom",
        \.passwordProtected: "muc#roomconfig_passwordprotectedroom"
    ] }

    init() {}

    init(form: DataForm) {
        for (path, variable) in Self.fieldNames {
            if let values = RoomConfigForm.value(form, variable) {
                self[keyPath: path] = values.first ?? ""
            }
        }
        for (path, variable) in Self.flagNames {
            if let values = RoomConfigForm.value(form, variable) {
                self[keyPath: path] = RoomConfigForm.booleanWord(values.first ?? "0") == "1"
            }
        }
    }

    /// The answers that differ from `original`, as `RoomConfigForm.submission` takes them.
    func changes(from original: RoomSettings) -> [String: [String]] {
        var out: [String: [String]] = [:]
        for (path, variable) in Self.fieldNames {
            if let value = self[keyPath: path], value != original[keyPath: path] {
                out[variable] = [value]
            }
        }
        for (path, variable) in Self.flagNames {
            if let value = self[keyPath: path], value != original[keyPath: path] {
                out[variable] = [value ? "1" : "0"]
            }
        }
        return out
    }

    /// OMEMO needs members-only and non-anonymous (XEP-0384 §5.7): whether
    /// these settings keep a room eligible, as far as they say.
    var allowsEncryption: Bool {
        membersOnly != false && (whois.map { $0 == "anyone" } ?? true)
    }

    /// The edit takes an encrypted room out of OMEMO's reach: the screen warns first.
    func disablesEncryption(comparedTo original: RoomSettings) -> Bool {
        original.allowsEncryption && !allowsEncryption
    }
}
