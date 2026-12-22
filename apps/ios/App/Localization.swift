import Foundation

enum InterfaceLanguage: String, CaseIterable, Identifiable {
    case system, chinese = "zh-Hans", english = "en", spanish = "es"
    static let preferenceKey = "interface.language"
    var id: String { rawValue }
    static var saved: Self { load(from: .standard) }
    static func load(from defaults: UserDefaults) -> Self {
        Self(rawValue: defaults.string(forKey: preferenceKey) ?? "") ?? .system
    }
    func save(to defaults: UserDefaults = .standard) {
        defaults.set(rawValue, forKey: Self.preferenceKey)
        // Per-app only. Framework dialogs read the override on the next launch.
        if self == .system { defaults.removeObject(forKey: "AppleLanguages") }
        else { defaults.set([rawValue], forKey: "AppleLanguages") }
    }
    // Read the global preference, excluding this app's AppleLanguages override.
    // Otherwise choosing System after relaunch would retain the explicit language.
    static var systemPreferredLanguages: [String] {
        UserDefaults.standard.persistentDomain(forName: UserDefaults.globalDomain)?["AppleLanguages"] as? [String] ?? Locale.preferredLanguages
    }
    func resolved(preferredLanguages: [String] = InterfaceLanguage.systemPreferredLanguages) -> Self {
        guard self == .system else { return self }
        let language = preferredLanguages.first?.lowercased().split(separator: "-").first
        switch language {
        case "zh": return .chinese
        case "es": return .spanish
        default: return .english
        }
    }
    var locale: Locale { Locale(identifier: resolved().rawValue) }
}

/// Localizes presentation only. Persisted states, account data and diagnostic IDs
/// retain their original values so switching languages never changes their meaning.
final class LocalizationCatalog {
    private let translations: [String: String]
    private let patterns: [(NSRegularExpression, String)]
    private let fragments: [(String, String)]
    private let cache = NSCache<NSString, NSString>()
    private static let token = try! NSRegularExpression(pattern: #"\{(\d+)\}"#)

    init(translations: [String: String]) {
        self.translations = translations
        patterns = translations.compactMap { source, translated in
            let matches = Self.token.matches(in: source, range: NSRange(source.startIndex..., in: source))
            guard !matches.isEmpty else { return nil }
            let text = source as NSString
            var expression = "^", cursor = 0
            for match in matches {
                expression += NSRegularExpression.escapedPattern(for: text.substring(with: NSRange(location: cursor, length: match.range.location - cursor)))
                expression += "([^。]*?)"
                cursor = NSMaxRange(match.range)
            }
            expression += NSRegularExpression.escapedPattern(for: text.substring(from: cursor)) + "$"
            guard let regex = try? NSRegularExpression(pattern: expression) else { return nil }
            return (regex, translated)
        }.sorted { $0.0.pattern.count == $1.0.pattern.count ? $0.0.pattern < $1.0.pattern : $0.0.pattern.count > $1.0.pattern.count }
        fragments = translations.filter { key, _ in
            !key.contains("{0}") && (key.hasPrefix(" ") || key.hasSuffix(" ") || key.hasSuffix("：") || key.hasPrefix("\n"))
        }.map { ($0.key, $0.value) }.sorted { $0.0.count > $1.0.count }
        cache.countLimit = 2000
    }

    func text(_ source: String, language: InterfaceLanguage) -> String {
        guard language.resolved() != .chinese else { return source }
        if let exact = translations[source] { return exact }
        guard source.unicodeScalars.contains(where: { (0x3400...0x9fff).contains($0.value) }) else { return source }
        if let cached = cache.object(forKey: source as NSString) { return cached as String }
        let translated = translate(source, language: language)
        cache.setObject(translated as NSString, forKey: source as NSString)
        return translated
    }
    private func translate(_ source: String, language: InterfaceLanguage) -> String {
        if let translated = translatedPattern(source) { return translated }
        // Error messages may carry an appended diagnostic. Translate only the
        // human-readable part, never the diagnostic code or embedded identifiers.
        if let split = source.range(of: "\n诊断：") {
            return text(String(source[..<split.lowerBound]), language: language) + (language.resolved() == .spanish ? "\nDiagnóstico: " : "\nDiagnostic: ") + source[split.upperBound...]
        }
        if source.contains("。") {
            let parts = source.components(separatedBy: "。")
            var result = ""
            var changed = false
            for index in parts.indices {
                let segment = index < parts.count - 1 ? parts[index] + "。" : parts[index]
                let translated = translateSingle(segment, language: language)
                if [".", "!", "?"].contains(result.last.map(String.init) ?? ""),
                   translated.first?.isWhitespace == false {
                    result += " "
                }
                result += translated
                changed = changed || translated != segment
            }
            if changed { return result }
        }
        return translateSingle(source, language: language)
    }
    private func translateSingle(_ source: String, language: InterfaceLanguage) -> String {
        if let exact = translations[source] { return exact }
        if let translated = translatedPattern(source) { return translated }
        for separator in ["\n", " · "] where source.contains(separator) {
            let parts = source.components(separatedBy: separator)
            let result = parts.map { text($0, language: language) }.joined(separator: separator)
            if result != source { return result }
        }
        var result = source
        for (fragment, translated) in fragments { result = result.replacingOccurrences(of: fragment, with: translated) }
        return result
    }
    private func translatedPattern(_ source: String) -> String? {
        let ns = source as NSString
        for (regex, translated) in patterns {
            guard let match = regex.firstMatch(in: source, range: NSRange(location: 0, length: ns.length)) else { continue }
            let values = (1..<match.numberOfRanges).map { ns.substring(with: match.range(at: $0)) }
            return Self.substitute(translated, values: values)
        }
        return nil
    }
    func format(_ source: String, values: [String], language: InterfaceLanguage) -> String {
        Self.substitute(language.resolved() == .chinese ? source : translations[source] ?? source, values: values)
    }
    private static func substitute(_ template: String, values: [String]) -> String {
        var result = template
        let original = template as NSString
        for match in token.matches(in: template, range: NSRange(location: 0, length: original.length)).reversed() {
            guard let index = Int(original.substring(with: match.range(at: 1))), values.indices.contains(index),
                  let range = Range(match.range, in: result) else { continue }
            result.replaceSubrange(range, with: values[index])
        }
        return result
    }
}

enum L10n {
    private static let english = loadEntries("en")
    static let catalog = LocalizationCatalog(translations: english)
    private static let spanish = LocalizationCatalog(
        translations: english.merging(loadEntries("es")) { _, translated in translated }
    )

    private static func loadEntries(_ code: String) -> [String: String] {
        let url = Bundle.main.url(forResource: code, withExtension: "json", subdirectory: "Localization")
        let data = url.flatMap { try? Data(contentsOf: $0) }
        return data.flatMap { try? JSONDecoder().decode([String: String].self, from: $0) } ?? [:]
    }

    private static var activeCatalog: LocalizationCatalog {
        InterfaceLanguage.saved.resolved() == .spanish ? spanish : catalog
    }
    static var locale: Locale { InterfaceLanguage.saved.locale }
    static func text(_ source: String) -> String { activeCatalog.text(source, language: .saved) }
    static func format(_ source: String, _ values: [String]) -> String { activeCatalog.format(source, values: values, language: .saved) }
    static func value<T>(_ value: T) -> String { text(String(describing: value)) }
    static func joined(_ values: [String]) -> String {
        let formatter = ListFormatter()
        formatter.locale = locale
        return formatter.string(from: values) ?? values.joined(separator: ", ")
    }
}
