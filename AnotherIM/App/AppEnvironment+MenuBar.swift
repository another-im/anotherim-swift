import Foundation

// MARK: - The Mac's menu bar icon

extension AppEnvironment {
    private static let menuBarIconKey = "MenuBarIcon"
    /// the accounts the menu bar's offline turned off, which the next status turns on again
    private static let menuBarOfflineKey = "MenuBarOffline"

    /// on by default, as anotherim-js's tray icon
    var showsMenuBarIcon: Bool {
        UserDefaults.standard.object(forKey: Self.menuBarIconKey) as? Bool ?? true
    }

    func setMenuBarIconShown(_ on: Bool) {
        objectWillChange.send()
        UserDefaults.standard.set(on, forKey: Self.menuBarIconKey)
        menuBar.show(on)
    }

    /// offline turns every enabled account off; any other status turns those back on, then sets the show
    /// of every enabled account, each keeping a status text of its own
    func setMenuBarStatus(_ status: MacMenuBar.Status) async {
        let defaults = UserDefaults.standard
        let taken = defaults.stringArray(forKey: Self.menuBarOfflineKey) ?? []
        if status == .offline {
            let enabled = accounts.filter(\.enabled).map(\.bareJID)
            defaults.set(Array(Set(taken + enabled.map(\.rawValue))), forKey: Self.menuBarOfflineKey)
            for account in enabled {
                try? await setAccountEnabled(false, for: account)
            }
            return
        }
        for account in accounts where !account.enabled && taken.contains(account.bareJID.rawValue) {
            try? await setAccountEnabled(true, for: account.bareJID)
        }
        defaults.removeObject(forKey: Self.menuBarOfflineKey)
        guard let api = try? xmppRuntime().api else { return }
        for account in accounts where account.enabled {
            let acc = account.bareJID.rawValue
            let own = try? await api.presenceOwn(acc)
            let followsMood = own.map { $0["follow_mood"].isNull || $0["follow_mood"].boolValue } ?? true
            let kept = followsMood ? "" : own?["explicit_status"].string ?? ""
            do {
                try await api.presenceSet(acc, show: status.rawValue, ownStatus: kept)
            } catch {
                logger.log("[presence]", .error, "menu bar status failed", ["error": error.localizedDescription])
            }
        }
    }
}
