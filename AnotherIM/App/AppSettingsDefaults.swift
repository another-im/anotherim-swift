import Foundation

enum AppSettingsDefaults {
    static func value<T: Codable>(
        forKey key: String,
        defaultValue: T,
        defaults: UserDefaults = .standard
    ) -> T {
        if
            let data = defaults.object(forKey: key) as? Data,
            let value = try? JSONDecoder().decode(T.self, from: data)
        {
            return value
        }
        return defaults.object(forKey: key) as? T ?? defaultValue
    }
}
