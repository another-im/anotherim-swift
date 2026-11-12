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
    /// Where they are online is the page's "Devices", not a fact.
    static func fields(card: ContactCard?, nick: String?, shownName: String) -> [ContactProfileField] {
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
        return fields.filter { !$0.value.isEmpty }
    }
}

/// One of their devices online, as the contact page's "Devices" lists it
/// (anotherim-js views/device-rows.ts): the glyph its caps' form names, the
/// client's name or the resource, the resource's own part after a name so
/// two devices of one client differ, and when it was last used.
struct ContactDevice: Identifiable, Equatable, Sendable {
    let resource: String
    /// The client identity's type from its caps: pc, phone, tablet, web, "".
    let form: String
    /// The client's name from its caps, "" until resolved.
    let client: String
    /// XEP-0319 idle since, microseconds; 0 in use now.
    let idleSince: Int64

    var id: String {
        resource
    }

    init(resource: String, form: String = "", client: String = "", idleSince: Int64 = 0) {
        self.resource = resource
        self.form = form
        self.client = client
        self.idleSince = idleSince
    }

    init(resource: String, presence: TackyPresence) {
        self.init(
            resource: resource,
            form: presence.raw["client_form"].stringValue,
            client: presence.clientName,
            idleSince: presence.idleSince
        )
    }

    /// The client's name, else the resource (device-rows.ts `deviceName`).
    var name: String {
        client.isEmpty ? resource : client
    }

    /// The resource after a client's name, its own part only (peer-presence.ts `deviceTag`).
    var tag: String? {
        guard !client.isEmpty, client != resource, !resource.isEmpty else { return nil }
        return resource.hasPrefix("\(client).") ? String(resource.dropFirst(client.count + 1)) : resource
    }

    /// A desktop, a phone or the web (peer-presence.ts `formIcon`).
    var systemImage: String {
        switch form {
        case "phone", "tablet", "handheld": return "iphone"
        case "web": return "globe"
        default: return "desktopcomputer"
        }
    }

    /// "was seen 4 hours ago" while idle (state/idle.ts `wasSeen`); nil in use.
    func seenText(now: Date = Date()) -> String? {
        guard idleSince > 0 else { return nil }
        let then = Date(timeIntervalSince1970: TimeInterval(idleSince) / 1_000_000)
        let ago = max(0, now.timeIntervalSince(then))
        let minutes = max(1, Int(ago / 60))
        if minutes < 60 {
            return String(localized: "ContactInfo.device.seenMinutes", defaultValue: "was seen \(minutes) minutes ago")
        }
        if ago < PersonLine.awayInterval {
            return String(localized: "ContactInfo.device.seenHours", defaultValue: "was seen \(minutes / 60) hours ago")
        }
        let when = then.formatted(.dateTime.day().month(.abbreviated).hour().minute())
        return String(localized: "ContactInfo.device.seenDate", defaultValue: "was seen \(when)")
    }

    /// The one used last first (device-rows.ts `byDeviceUse`): in use, then
    /// the one idle the shortest, then by resource.
    static func byUse(_ lhs: ContactDevice, _ rhs: ContactDevice) -> Bool {
        if (lhs.idleSince == 0) != (rhs.idleSince == 0) { return lhs.idleSince == 0 }
        if lhs.idleSince != rhs.idleSince { return lhs.idleSince > rhs.idleSince }
        return lhs.resource.localizedCaseInsensitiveCompare(rhs.resource) == .orderedAscending
    }
}

/// The time where they are, from one of their devices' XEP-0202 answer
/// (`caps time`): their zone's offset, and their clock's from ours.
struct ContactLocalTime: Equatable, Sendable {
    /// Seconds east of UTC.
    let zoneOffset: Int
    /// Their clock less ours.
    let clockOffset: TimeInterval

    /// From the reply; nil for a zone offset that is not XEP-0082's TZD.
    init?(_ reply: TackyTypes.CapsTimeReply) {
        guard let zone = Self.seconds(tzo: reply.tzo) else { return nil }
        zoneOffset = zone
        clockOffset = TimeInterval(reply.offsetMs) / 1000
    }

    init(zoneOffset: Int, clockOffset: TimeInterval = 0) {
        self.zoneOffset = zoneOffset
        self.clockOffset = clockOffset
    }

    /// "Z", "+03:00", "-05:30" as seconds east of UTC.
    static func seconds(tzo: String) -> Int? {
        let text = tzo.trimmingCharacters(in: .whitespaces)
        if text == "Z" { return 0 }
        guard text.count == 6, let sign = text.first, sign == "+" || sign == "-" else { return nil }
        let parts = text.dropFirst().split(separator: ":")
        guard parts.count == 2, let hours = Int(parts[0]), let minutes = Int(parts[1]), hours < 24, minutes < 60 else { return nil }
        let value = hours * 3600 + minutes * 60
        return sign == "-" ? -value : value
    }

    /// Their clock now, in their zone: "22:31 there" (contact-info.ts's words).
    func text(now: Date = Date()) -> String {
        var style = Date.FormatStyle(date: .omitted, time: .shortened)
        style.timeZone = TimeZone(secondsFromGMT: zoneOffset) ?? .gmt
        let time = now.addingTimeInterval(clockOffset).formatted(style)
        return String(localized: "ContactInfo.localTime.there", defaultValue: "\(time) there")
    }

    /// Whether it is another time there than here, worth saying.
    func differs(from zone: TimeZone = .current, now: Date = Date()) -> Bool {
        zone.secondsFromGMT(for: now) != zoneOffset
    }
}

extension TackyAPI {
    /// A contact's whole public vCard (`vcard fetch`), every field the
    /// contact page lists; `vcardFetch` keeps only the names.
    func vcardCard(_ acc: String, jid: String) async throws -> TackyTypes.VcardCard {
        try await backend.call(TackyWire.Vcard.fetch(acc: acc, jid: jid))
    }
}
