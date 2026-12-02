import Foundation

public enum L10n {
    public static func string(_ key: String) -> String {
        let localized = NSLocalizedString(key, comment: "")
        guard localized == key,
              let path = Bundle.main.path(forResource: "en", ofType: "lproj"),
              let english = Bundle(path: path) else { return localized }
        return english.localizedString(forKey: key, value: key, table: nil)
    }

    public static func format(_ key: String, _ arguments: CVarArg...) -> String {
        String(format: string(key), locale: Locale.current, arguments: arguments)
    }
}
