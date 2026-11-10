import Foundation

/// The owner form's everyday questions drawn as the app's own rows, in three
/// groups, and the rest of the server's form under "More settings"
/// (anotherim-js state/room-config.ts `COMMON` and `splitConfig`). A field
/// the server's form lacks is not drawn; one whose type is not what its row
/// expects stays with the rest.
enum RoomConfigLayout {
    /// How a first-class field is drawn.
    enum Kind: Equatable, Sendable {
        case toggle
        case text
        case choice
    }

    /// Which group it sits in.
    enum Group: Int, CaseIterable, Sendable {
        /// Name and description.
        case about
        /// Who can join.
        case access
        /// In the group.
        case inside
    }

    struct Spec: Equatable, Sendable {
        /// The vars that mean it: the registry's, and a server's older spelling.
        let variables: [String]
        let kind: Kind
        let group: Group
        let title: String
        var subtitle: String?
    }

    /// A first-class field the form has: its spec and the server's field.
    struct Common: Equatable, Sendable, Identifiable {
        let spec: Spec
        let field: DataFormField

        var id: String { field.variable }
    }

    /// The first-class fields, in the order they are drawn (room-config.ts
    /// `COMMON`, with the password the web leaves to the rest).
    static var specs: [Spec] { [
        Spec(variables: ["muc#roomconfig_roomname"], kind: .text, group: .about, title: String(localized: "Rooms.settings.name", defaultValue: "Name")),
        Spec(variables: ["muc#roomconfig_roomdesc"], kind: .text, group: .about, title: String(localized: "Rooms.settings.description", defaultValue: "Description")),
        Spec(
            variables: ["muc#roomconfig_membersonly"], kind: .toggle, group: .access,
            title: String(localized: "Rooms.settings.membersOnly", defaultValue: "Members only"),
            subtitle: String(localized: "Rooms.settings.membersOnly.caption", defaultValue: "Only people made members can join. Off, anyone with the address can.")
        ),
        Spec(
            variables: ["muc#roomconfig_publicroom"], kind: .toggle, group: .access,
            title: String(localized: "Rooms.settings.public", defaultValue: "Listed publicly"),
            subtitle: String(localized: "Rooms.settings.public.caption", defaultValue: "Shown in the server's list of groups, for anyone to find.")
        ),
        Spec(
            variables: ["muc#roomconfig_persistentroom"], kind: .toggle, group: .access,
            title: String(localized: "Rooms.settings.persistent", defaultValue: "Keep when empty"),
            subtitle: String(localized: "Rooms.settings.persistent.caption", defaultValue: "The group stays when the last person leaves. Off, it goes with them.")
        ),
        Spec(variables: ["muc#roomconfig_maxusers"], kind: .choice, group: .access, title: String(localized: "Rooms.settings.maxUsers", defaultValue: "Most people at once")),
        Spec(
            variables: ["muc#roomconfig_passwordprotectedroom"], kind: .toggle, group: .access,
            title: String(localized: "Rooms.edit.passwordProtected", defaultValue: "Needs a password")
        ),
        Spec(
            variables: ["muc#roomconfig_moderatedroom", "muc#roomconfig_moderated"], kind: .toggle, group: .inside,
            title: String(localized: "Rooms.settings.moderated", defaultValue: "Moderated"),
            subtitle: String(localized: "Rooms.settings.moderated.caption", defaultValue: "Only people given a voice can write. Newcomers are visitors until then.")
        ),
        Spec(variables: ["muc#roomconfig_whois"], kind: .choice, group: .inside, title: String(localized: "Rooms.settings.whois", defaultValue: "Who sees real addresses")),
        Spec(variables: ["muc#roomconfig_allowinvites"], kind: .toggle, group: .inside, title: String(localized: "Rooms.settings.allowInvites", defaultValue: "Anyone can invite people")),
        Spec(variables: ["muc#roomconfig_changesubject"], kind: .toggle, group: .inside, title: String(localized: "Rooms.settings.changeSubject", defaultValue: "Anyone can change the subject")),
        Spec(
            variables: ["muc#roomconfig_mam", "mam"], kind: .toggle, group: .inside,
            title: String(localized: "Rooms.settings.mam", defaultValue: "Keep message history"),
            subtitle: String(localized: "Rooms.settings.mam.caption", defaultValue: "The group archives its messages, for newcomers and your other devices.")
        )
    ] }

    /// The password's own var: a field under "Needs a password", shown while it is on.
    static let secretVariable = "muc#roomconfig_roomsecret"
    static let passwordFlagVariable = "muc#roomconfig_passwordprotectedroom"

    /// The form split for drawing: the first-class fields it has, in
    /// `specs`' order, and every other field (the password's own, the
    /// hidden ones and the server's extras) for the generic form.
    static func split(_ form: DataForm) -> (common: [Common], rest: [DataFormField]) {
        var taken = Set<String>()
        var common: [Common] = []
        for spec in specs {
            guard let field = form.fields.first(where: { spec.variables.contains($0.variable) && fits(spec.kind, $0.type) }) else { continue }
            taken.insert(field.variable)
            common.append(Common(spec: spec, field: field))
        }
        if taken.contains(passwordFlagVariable) {
            taken.insert(secretVariable)
        }
        return (common, form.fields.filter { !taken.contains($0.variable) })
    }

    /// Whether a field of `type` can be drawn as `kind` (room-config.ts `fits`).
    static func fits(_ kind: Kind, _ type: String) -> Bool {
        let type = type.isEmpty ? "text-single" : type
        switch kind {
        case .toggle: return type == "boolean"
        case .text: return type == "text-single" || type == "text-multi"
        case .choice: return type == "list-single" || type == "text-single"
        }
    }

    /// Our words for the options the registry names; anything else keeps the server's label.
    static func optionLabel(variable: String, option: DataFormOption) -> String {
        if variable == "muc#roomconfig_whois" {
            switch option.value {
            case "moderators": return String(localized: "Rooms.edit.whois.moderators", defaultValue: "Moderators")
            case "anyone": return String(localized: "Rooms.edit.whois.anyone", defaultValue: "Everyone")
            default: break
            }
        }
        return option.label.isEmpty ? option.value : option.label
    }
}
