import Foundation

/// A resource's client as its presence says it (`presence resources`): the name its caps give (XEP-0115) and,
/// where they carry the XEP-0232 form, its software and system.
struct DeviceClient: Equatable, Sendable {
    var name = ""
    var software = ""
    var system = ""

    /// "Gajim · Linux"; the system is left out when the software names it, "" when nothing was said
    var words: String {
        let software = software.isEmpty ? name : software
        if software.isEmpty { return system }
        if system.isEmpty || software.lowercased().contains(system.lowercased()) { return software }
        return "\(software) · \(system)"
    }
}

/// A device by a name people can read, the first found: its own name for itself (the OMEMO 2 label), the client of
/// the resource it last wrote from, that resource. Display only: nothing here decides trust.
enum DeviceName {
    static func name(label: String, client: DeviceClient?, resource: String) -> String {
        let label = label.trimmingCharacters(in: .whitespacesAndNewlines)
        if !label.isEmpty { return label }
        let words = client?.words ?? ""
        return words.isEmpty ? resource : words
    }

    /// the clients of a person's resources online now, by resource; none when the read fails
    static func clients(_ api: TackyAPI, account: String, jid: String) async -> [String: DeviceClient] {
        let resources = (try? await api.presenceResources(account, jid: jid)) ?? [:]
        return resources.compactMapValues(\.client)
    }
}
