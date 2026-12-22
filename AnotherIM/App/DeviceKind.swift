import UIKit

/// which device this is, for the words and glyphs that name it
enum DeviceKind {
    case iPhone, iPad, mac

    @MainActor static var current: DeviceKind {
        if ProcessInfo.processInfo.isMacCatalystApp { return .mac }
        return UIDevice.current.userInterfaceIdiom == .pad ? .iPad : .iPhone
    }

    var syncedTitle: String {
        switch self {
        case .iPhone: String(localized: "Privacy.syncedOn.iphone", defaultValue: "Synced on this iPhone")
        case .iPad: String(localized: "Privacy.syncedOn.ipad", defaultValue: "Synced on this iPad")
        case .mac: String(localized: "Privacy.syncedOn.mac", defaultValue: "Synced on this Mac")
        }
    }

    var symbol: String {
        switch self {
        case .iPhone: "iphone"
        case .iPad: "ipad"
        case .mac: "laptopcomputer"
        }
    }
}
