import Foundation

/// Minimal two-language localization that needs no compiled resources
/// (String Catalogs require Xcode; this builds with the Command Line Tools alone).
/// The UI is French when the Mac's preferred language is French, English otherwise.
enum Lang {
    static let isFrench: Bool = {
        guard let first = Locale.preferredLanguages.first else { return false }
        return first.lowercased().hasPrefix("fr")
    }()
}

/// Returns the English or French string depending on the system language.
func tr(_ en: String, _ fr: String) -> String {
    Lang.isFrench ? fr : en
}

/// Simple plural helper: `plural(n, "line", "lines", "ligne", "lignes")`.
func plural(_ n: Int, _ enOne: String, _ enMany: String, _ frOne: String, _ frMany: String) -> String {
    Lang.isFrench ? (n > 1 ? frMany : frOne) : (n == 1 ? enOne : enMany)
}
