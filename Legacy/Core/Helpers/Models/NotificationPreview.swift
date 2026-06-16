import Foundation

enum NotificationPreview: String, CaseIterable, Identifiable, Codable {
    case nameAndMessage
    case onlyName
    case hidden

    var id: String { rawValue }

    var title: String {
        switch self {
        case .nameAndMessage:
            L10n.Preferences.Notifications.DisplayMode.Options.nameAndMessage

        case .onlyName:
            L10n.Preferences.Notifications.DisplayMode.Options.onlyName

        case .hidden:
            L10n.Preferences.Notifications.DisplayMode.Options.hidden
        }
    }
}
