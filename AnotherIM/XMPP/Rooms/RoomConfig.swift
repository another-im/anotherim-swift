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
}
