import SwiftUI

/// The network a chat goes through when it is not XMPP, told by its
/// gateway's XEP-0030 identity type as the bridges spell it (anotherim-js
/// state/network-badge.ts). A type with no mark of its own is a bridge all
/// the same: the contact is on another network.
enum ChatNetwork: String, Equatable, Sendable {
    case telegram, matrix, whatsapp, signal, discord, irc, phone, facebook, slack, skype, email, bridge

    init(gatewayType: String) {
        switch gatewayType.trimmingCharacters(in: .whitespaces).lowercased() {
        case "telegram": self = .telegram
        case "matrix": self = .matrix
        case "whatsapp": self = .whatsapp
        case "signal": self = .signal
        case "discord": self = .discord
        case "irc": self = .irc
        case "sms", "sip", "pstn", "telephone", "phone": self = .phone
        case "facebook", "messenger", "facebook-messenger": self = .facebook
        case "slack": self = .slack
        case "skype": self = .skype
        case "smtp", "email", "mail": self = .email
        default: self = .bridge
        }
    }

    /// The network's colour (anotherim-js views/network-marks.ts).
    var color: Color {
        let hex: UInt32 = switch self {
        case .telegram: 0x229ED9
        case .matrix: 0x3C4250
        case .whatsapp: 0x1DAA61
        case .signal: 0x3A76F0
        case .discord: 0x5865F2
        case .irc, .bridge: 0x6B7280
        case .phone: 0x4B8B5E
        case .facebook: 0x0866FF
        case .slack: 0x611F69
        case .skype: 0x0078D4
        case .email: 0xC2410C
        }
        return Color(
            red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255
        )
    }

    /// The colour of its symbol with no disc under it: Matrix's and Slack's are too dark to be seen on the dark
    /// theme's ground, and take the words' colour there.
    var ink: Color {
        guard self == .matrix || self == .slack else { return color }
        let (light, dark) = (UIColor(color), UIColor(SharedStyle.Colors.Text.main))
        return Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? dark.resolvedColor(with: $0) : light })
    }

    /// A system glyph where one says the network; the bridge's otherwise.
    var symbol: String {
        switch self {
        case .telegram: "paperplane.fill"
        case .phone: "phone.fill"
        case .email: "envelope.fill"
        case .irc: "number"
        case .matrix, .whatsapp, .signal, .discord, .facebook, .slack, .skype, .bridge: "arrow.left.arrow.right"
        }
    }

    var name: String {
        switch self {
        case .telegram: "Telegram"
        case .matrix: "Matrix"
        case .whatsapp: "WhatsApp"
        case .signal: "Signal"
        case .discord: "Discord"
        case .irc: "IRC"
        case .phone: String(localized: "Network.phone", defaultValue: "Telephone")
        case .facebook: "Messenger"
        case .slack: "Slack"
        case .skype: "Skype"
        case .email: String(localized: "Network.email", defaultValue: "Email")
        case .bridge: String(localized: "Network.bridge", defaultValue: "Bridge")
        }
    }

    func label(isRoom: Bool) -> String {
        isRoom
            ? String(localized: "Network.badge.room", defaultValue: "\(name) room")
            : String(localized: "Network.badge.contact", defaultValue: "\(name) contact")
    }
}
