import Foundation

enum InterfaceLanguage: String, CaseIterable, Identifiable {
    case system, chinese = "zh-Hans", english = "en", japanese = "ja"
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
        // The first supported language in the preference list wins; a later
        // supported language must not override an earlier one.
        for language in preferredLanguages.map({ $0.lowercased() }) {
            if language.hasPrefix("zh") { return .chinese }
            if language.hasPrefix("ja") { return .japanese }
            if language.hasPrefix("en") { return .english }
        }
        return .english
    }
    var locale: Locale { Locale(identifier: resolved().rawValue) }
}

/// Localizes presentation only. Persisted states, account data and diagnostic IDs
/// retain their original values so switching languages never changes their meaning.
final class LocalizationCatalog {
    private struct LanguageCatalog {
        let translations: [String: String]
        let patterns: [(NSRegularExpression, String)]
        let fragments: [(String, String)]
    }
    private let english: LanguageCatalog
    private let japanese: LanguageCatalog
    private let cache = NSCache<NSString, NSString>()
    private static let token = try! NSRegularExpression(pattern: #"\{(\d+)\}"#)

    init(translations: [String: String], japaneseTranslations: [String: String] = [:]) {
        english = Self.makeCatalog(translations)
        japanese = Self.makeCatalog(japaneseTranslations)
        cache.countLimit = 2000
    }

    private static func makeCatalog(_ translations: [String: String]) -> LanguageCatalog {
        LanguageCatalog(
            translations: translations,
            patterns: makePatterns(translations),
            fragments: makeFragments(translations)
        )
    }

    private static func makePatterns(_ translations: [String: String]) -> [(NSRegularExpression, String)] {
        let patterns: [(NSRegularExpression, String)] = translations.compactMap { source, translated in
            makePattern(source: source, translated: translated)
        }
        return patterns.sorted(by: patternOrder)
    }

    private static func patternOrder(_ lhs: (NSRegularExpression, String), _ rhs: (NSRegularExpression, String)) -> Bool {
        if lhs.0.pattern.count != rhs.0.pattern.count { return lhs.0.pattern.count > rhs.0.pattern.count }
        return lhs.0.pattern < rhs.0.pattern
    }

    private static func makePattern(source: String, translated: String) -> (NSRegularExpression, String)? {
        let matches = token.matches(in: source, range: NSRange(source.startIndex..., in: source))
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
    }

    private static func makeFragments(_ translations: [String: String]) -> [(String, String)] {
        let fragments: [(String, String)] = translations.filter { key, _ in
            !key.contains("{0}") && (key.hasPrefix(" ") || key.hasSuffix(" ") || key.hasSuffix("：") || key.hasPrefix("\n"))
        }.map { ($0.key, $0.value) }
        return fragments.sorted { $0.0.count > $1.0.count }
    }

    func text(_ source: String, language: InterfaceLanguage) -> String {
        let resolved = language.resolved()
        guard resolved == .english || resolved == .japanese else { return source }
        let catalog = resolved == .japanese ? japanese : english
        if let exact = catalog.translations[source] { return exact }
        guard source.unicodeScalars.contains(where: { (0x3400...0x9fff).contains($0.value) }) else { return source }
        let cacheKey = "\(resolved.rawValue):\(source)" as NSString
        if let cached = cache.object(forKey: cacheKey) { return cached as String }
        let translated = translate(source, catalog: catalog, language: resolved)
        cache.setObject(translated as NSString, forKey: cacheKey)
        return translated
    }
    private func translate(_ source: String, catalog: LanguageCatalog, language: InterfaceLanguage) -> String {
        if let translated = translatedPattern(source, catalog: catalog) { return translated }
        // Error messages may carry an appended diagnostic. Translate only the
        // human-readable part, never the diagnostic code or embedded identifiers.
        if let split = source.range(of: "\n诊断：") {
            let diagnostic = language == .japanese ? "\n診断：" : "\nDiagnostic: "
            return text(String(source[..<split.lowerBound]), language: language) + diagnostic + source[split.upperBound...]
        }
        if source.contains("。") {
            let parts = source.components(separatedBy: "。")
            var result = ""
            var changed = false
            for index in parts.indices {
                let segment = index < parts.count - 1 ? parts[index] + "。" : parts[index]
                let translated = translateSingle(segment, catalog: catalog, language: language)
                if [".", "!", "?"].contains(result.last.map(String.init) ?? ""),
                   translated.first?.isWhitespace == false {
                    result += " "
                }
                result += translated
                changed = changed || translated != segment
            }
            if changed { return result }
        }
        return translateSingle(source, catalog: catalog, language: language)
    }
    private func translateSingle(_ source: String, catalog: LanguageCatalog, language: InterfaceLanguage) -> String {
        if let exact = catalog.translations[source] { return exact }
        if let translated = translatedPattern(source, catalog: catalog) { return translated }
        for separator in ["\n", " · "] where source.contains(separator) {
            let parts = source.components(separatedBy: separator)
            let result = parts.map { text($0, language: language) }.joined(separator: separator)
            if result != source { return result }
        }
        var result = source
        for (fragment, translated) in catalog.fragments { result = result.replacingOccurrences(of: fragment, with: translated) }
        return result
    }
    private func translatedPattern(_ source: String, catalog: LanguageCatalog) -> String? {
        let ns = source as NSString
        for (regex, translated) in catalog.patterns {
            guard let match = regex.firstMatch(in: source, range: NSRange(location: 0, length: ns.length)) else { continue }
            let values = (1..<match.numberOfRanges).map { ns.substring(with: match.range(at: $0)) }
            return Self.substitute(translated, values: values)
        }
        return nil
    }
    func format(_ source: String, values: [String], language: InterfaceLanguage) -> String {
        let resolved = language.resolved()
        let translations = resolved == .japanese ? japanese.translations : english.translations
        guard resolved == .english || resolved == .japanese else { return Self.substitute(source, values: values) }
        return Self.substitute(translations[source] ?? source, values: values)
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
    static let catalog: LocalizationCatalog = {
        func load(_ name: String) -> [String: String] {
            let url = Bundle.main.url(forResource: name, withExtension: "json", subdirectory: "Localization")
            return url.flatMap { try? Data(contentsOf: $0) }.flatMap { try? JSONDecoder().decode([String: String].self, from: $0) } ?? [:]
        }
        return LocalizationCatalog(translations: load("en"), japaneseTranslations: load("ja"))
    }()
    static var locale: Locale { InterfaceLanguage.saved.locale }
    static func text(_ source: String) -> String { catalog.text(source, language: .saved) }
    static func format(_ source: String, _ values: [String]) -> String { catalog.format(source, values: values, language: .saved) }
    static func value<T>(_ value: T) -> String { text(String(describing: value)) }
    static func joined(_ values: [String]) -> String {
        let formatter = ListFormatter()
        formatter.locale = locale
        return formatter.string(from: values) ?? values.joined(separator: ", ")
    }
}
