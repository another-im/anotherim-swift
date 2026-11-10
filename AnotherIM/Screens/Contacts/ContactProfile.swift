import Foundation

/// A contact's public vCard as the contact page lists it (anotherim-js
/// contact-info.ts `#profileFacts`): `vcard fetch`'s whole card, not only
/// the names `VCardInfo` keeps.
struct ContactCard: Equatable, Sendable {
    var fullName = ""
    var given = ""
    var family = ""
    var nickname = ""
    var emails: [String] = []
    var phones: [String] = []
    var org = ""
    var orgUnit = ""
    var title = ""
    var role = ""
    var birthday = ""
    var url = ""
    var about = ""

    init() {}

    init(_ card: TackyTypes.VcardCard) {
        fullName = Self.clean(card.fn)
        given = Self.clean(card.given)
        family = Self.clean(card.family)
        nickname = Self.clean(card.nickname)
        emails = (card.email ?? []).map { Self.clean($0) }.filter { !$0.isEmpty }
        phones = (card.tel ?? []).map { Self.clean($0) }.filter { !$0.isEmpty }
        org = Self.clean(card.org)
        orgUnit = Self.clean(card.orgunit)
        title = Self.clean(card.title)
        role = Self.clean(card.role)
        birthday = Self.clean(card.bday)
        url = Self.clean(card.url)
        about = Self.clean(card.desc)
    }

    private static func clean(_ value: String?) -> String {
        (value ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// One fact under the header: a value over its caption.
struct ContactProfileField: Equatable, Identifiable, Sendable {
    enum Kind: Equatable, Sendable {
        case fullName
        case given
        case family
        case nickname
        case email
        case phone
        case organisation
        case title
        case birthday
        case website
        case about
        case onlineOn
    }

    let kind: Kind
    let value: String

    /// Several emails or phones share a kind, so the value is part of the id.
    var id: String {
        "\(kind)\n\(value)"
    }

    var caption: String {
        switch kind {
        case .fullName: return String(localized: .settingsProfileFullName)
        case .given: return String(localized: "ContactInfo.field.given", defaultValue: "Given name")
        case .family: return String(localized: "ContactInfo.field.family", defaultValue: "Family name")
        case .nickname: return String(localized: .settingsProfileNickname)
        case .email: return String(localized: "ContactInfo.field.email", defaultValue: "Email")
        case .phone: return String(localized: "ContactInfo.field.phone", defaultValue: "Phone")
        case .organisation: return String(localized: "ContactInfo.field.organisation", defaultValue: "Organisation")
        case .title: return String(localized: "ContactInfo.field.title", defaultValue: "Title")
        case .birthday: return String(localized: "ContactInfo.field.birthday", defaultValue: "Birthday")
        case .website: return String(localized: "ContactInfo.field.website", defaultValue: "Website")
        case .about: return String(localized: "ContactInfo.field.about", defaultValue: "About")
        case .onlineOn: return String(localized: "ContactInfo.field.onlineOn", defaultValue: "Online on")
        }
    }

    /// Where a tap on the value goes: mail, a call, the site; nil for text.
    var link: URL? {
        switch kind {
        case .email:
            // The address alone: a peer's `?subject=`/`&bcc=` is not passed on.
            let address = value.split(separator: "?", maxSplits: 1).first.map(String.init) ?? ""
            guard address.contains("@"), let encoded = address.addingPercentEncoding(withAllowedCharacters: .urlUserAllowed.union(["@"])) else { return nil }
            return URL(string: "mailto:\(encoded)")

        case .phone:
            let digits = value.filter { $0.isNumber || $0 == "+" }
            return digits.isEmpty ? nil : URL(string: "tel:\(digits)")

        case .website:
            // A peer's vCard: only a web page opens, never another app's scheme.
            guard let url = URL(string: value) else { return nil }
            let web = url.scheme == nil ? URL(string: "https://\(value)") : url
            guard let scheme = web?.scheme?.lowercased(), scheme == "http" || scheme == "https" else { return nil }
            return web

        default:
            return nil
        }
    }

    /// The facts in the web's order, each only when it says something: a
    /// name equal to the one in the header is not said twice, and `nick`
    /// (XEP-0172, `nick get`) stands in for a card without a nickname.
    /// `resources` are the names of the devices they are online on.
    static func fields(card: ContactCard?, nick: String?, shownName: String, resources: [String] = []) -> [ContactProfileField] {
        let card = card ?? ContactCard()
        let nickname = card.nickname.isEmpty ? (nick ?? "").trimmingCharacters(in: .whitespacesAndNewlines) : card.nickname
        var fields: [ContactProfileField] = [
            ContactProfileField(kind: .fullName, value: card.fullName),
            ContactProfileField(kind: .given, value: card.given),
            ContactProfileField(kind: .family, value: card.family),
            ContactProfileField(kind: .nickname, value: nickname)
        ]
        .filter { !$0.value.isEmpty && $0.value != shownName }
        fields += card.emails.map { ContactProfileField(kind: .email, value: $0) }
        fields += card.phones.map { ContactProfileField(kind: .phone, value: $0) }
        fields.append(ContactProfileField(kind: .organisation, value: [card.org, card.orgUnit].filter { !$0.isEmpty }.joined(separator: ", ")))
        fields.append(ContactProfileField(kind: .title, value: [card.title, card.role].filter { !$0.isEmpty }.joined(separator: ", ")))
        fields.append(ContactProfileField(kind: .birthday, value: card.birthday))
        fields.append(ContactProfileField(kind: .website, value: card.url))
        fields.append(ContactProfileField(kind: .about, value: card.about))
        let devices = resources.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        fields.append(ContactProfileField(kind: .onlineOn, value: devices.joined(separator: ", ")))
        return fields.filter { !$0.value.isEmpty }
    }
}

/// The contact page's one line about OMEMO (the web's Encryption tile and
/// its window say the rest): off, or on to how many of their devices and
/// how many of those still want a look.
enum ContactEncryptionSummary {
    /// Nil until `omemo is_enabled` has answered.
    static func text(enabled: Bool?, devices: [OMEMODevice]) -> String? {
        guard let enabled else { return nil }
        guard enabled else {
            return String(localized: "ContactInfo.encryption.off", defaultValue: "Not encrypted")
        }
        let active = devices.filter(\.active)
        guard !active.isEmpty else {
            return String(localized: "ContactInfo.encryption.noKeys", defaultValue: "Encrypted · no keys yet")
        }
        var parts = [
            active.count == 1
                ? String(localized: "ContactInfo.encryption.oneDevice", defaultValue: "Encrypted · 1 device")
                : String(localized: "ContactInfo.encryption.devices", defaultValue: "Encrypted · \(active.count) devices")
        ]
        let unverified = active.filter { $0.trust == .undecided }.count
        if unverified > 0 {
            parts.append(String(localized: "ContactInfo.encryption.unverified", defaultValue: "\(unverified) not verified"))
        }
        let changed = active.filter(\.trust.isCompromised).count
        if changed == 1 {
            parts.append(String(localized: "ContactInfo.encryption.oneChanged", defaultValue: "1 key changed"))
        } else if changed > 1 {
            parts.append(String(localized: "ContactInfo.encryption.changed", defaultValue: "\(changed) keys changed"))
        }
        return parts.joined(separator: ", ")
    }

    /// Whether the line is a warning: a key changed, or encryption is on with nothing to encrypt to.
    static func needsAttention(enabled: Bool?, devices: [OMEMODevice]) -> Bool {
        guard enabled == true else { return false }
        let active = devices.filter(\.active)
        return active.isEmpty || active.contains { $0.trust.isCompromised }
    }
}

extension TackyAPI {
    /// A contact's whole public vCard (`vcard fetch`), every field the
    /// contact page lists; `vcardFetch` keeps only the names.
    func vcardCard(_ acc: String, jid: String) async throws -> TackyTypes.VcardCard {
        try await backend.call(TackyWire.Vcard.fetch(acc: acc, jid: jid))
    }
}
