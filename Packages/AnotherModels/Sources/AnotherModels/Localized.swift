import Foundation

/// The words in the user's language from this package's catalog: the
/// previews and call titles every screen shows. The English key itself
/// where the catalog has none (Linux has no `String(localized:bundle:)`).
func localized(_ key: String) -> String {
    Bundle.module.localizedString(forKey: key, value: key, table: nil)
}

/// A phrase with one argument (`%lld` counted by the catalog's plural forms, or `%@`).
func localized(_ key: String, _ argument: any CVarArg) -> String {
    String.localizedStringWithFormat(localized(key), argument)
}
