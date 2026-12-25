import Foundation

/// The languages PhotoWise speaks. iOS has no Sinhala system language, so the choice is offered in the app as well.
enum AppLanguage {
    static let all = [("en", "English"), ("si", "සිංහල")]
    /// What the running app shows. A new choice takes effect at the next launch, as iOS reads it only then.
    static var current: String { Bundle.main.preferredLocalizations.first == "si" ? "si" : "en" }
    static var chosen: String {
        get { UserDefaults.standard.stringArray(forKey: "AppleLanguages")?.first?.hasPrefix("si") == true ? "si" : "en" }
        set { UserDefaults.standard.set([newValue], forKey: "AppleLanguages") }
    }
}

/// A translated string, for places that need a String and not a Text.
func tr(_ key: String.LocalizationValue) -> String { String(localized: key) }
/// Translates text that comes from the core package, which knows only English.
func trCore(_ english: String) -> String { Bundle.main.localizedString(forKey: english, value: english, table: nil) }

/// Reasons for a recommendation are saved in English, some with figures in them.
func trReason(_ s: String) -> String {
    func after(_ start: String) -> String? { s.hasPrefix(start) ? String(s.dropFirst(start.count)) : nil }
    if let size = after("Highest resolution, ") { return tr("Highest resolution, \(size)") }
    if let rest = after("Sharpest of ")?.components(separatedBy: ", "), rest.count == 2 { return tr("Sharpest of \(rest[0]), \(rest[1])") }
    if let score = after("Best exposure, ") { return tr("Best exposure, \(score)") }
    return trCore(s)
}
