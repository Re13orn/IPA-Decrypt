import Foundation

@main struct LocalizationTests {
    static func main() throws {
        if CommandLine.arguments.count == 4, CommandLine.arguments[1] == "--read-preference" {
            let defaults = UserDefaults(suiteName: CommandLine.arguments[2])!
            precondition(InterfaceLanguage.load(from: defaults).rawValue == CommandLine.arguments[3])
            print("PASS: preference restored in a separate process")
            return
        }
        let url = URL(fileURLWithPath: CommandLine.arguments[1])
        let entries = try JSONDecoder().decode([String: String].self, from: Data(contentsOf: url))
        precondition(entries.count >= 900)
        let catalog = LocalizationCatalog(translations: entries)
        let token = try NSRegularExpression(pattern: #"\{\d+\}"#)
        for (source, translated) in entries {
            precondition(!translated.isEmpty)
            precondition(!translated.unicodeScalars.contains { (0x4e00...0x9fff).contains($0.value) }, source)
            func tokens(_ s: String) -> Set<String> {
                Set(token.matches(in: s, range: NSRange(s.startIndex..., in: s)).map { (s as NSString).substring(with: $0.range) })
            }
            precondition(tokens(source) == tokens(translated), source)
            precondition(catalog.text(source, language: .english) == translated, source)
            precondition(catalog.text(source, language: .chinese) == source, source)
        }
        for (source, _) in entries where source.contains("{0}") {
            let values = ["SyntheticApp", "17", "com.example.item", "value"]
            let rendered = catalog.format(source, values: values, language: .chinese)
            let expected = catalog.format(source, values: values, language: .english)
            precondition(catalog.text(rendered, language: .english) == expected, "Dynamic template mismatch: \(source)")
        }
        precondition(InterfaceLanguage.system.resolved(preferredLanguages: ["zh-Hans-CN"]) == .chinese)
        precondition(InterfaceLanguage.system.resolved(preferredLanguages: ["en-GB"]) == .english)
        precondition(InterfaceLanguage.system.resolved(preferredLanguages: ["fr-FR"]) == .english)
        precondition(InterfaceLanguage.chinese.resolved(preferredLanguages: ["en"]) == .chinese)
        precondition(InterfaceLanguage.english.resolved(preferredLanguages: ["zh"]) == .english)
        precondition(catalog.text("下载中", language: .english) == "Downloading")
        precondition(catalog.text("已保存 12 个凭据", language: .english) == "Saved credentials: 12")
        precondition(catalog.text("FairPlay 凭据与此 IPA 的许可证不匹配。\n诊断：license/test HTTP 403", language: .english) == "The FairPlay credential does not match this IPA's license.\nDiagnostic: license/test HTTP 403")
        precondition(catalog.format("“{0}” · {1} 个结果", values: ["测试 App {1}", "12"], language: .english) == "“测试 App {1}” · Results: 12")
        precondition(catalog.format("添加 {0} 账户", values: ["App Store"], language: .english) == "Add App Store Account")
        precondition(catalog.format("等待切换到 {0}", values: ["test@example.com"], language: .english) == "Waiting to switch to test@example.com")
        precondition(catalog.format("相同内容也保存在：{0}", values: ["A, B"], language: .english) == "Identical content is also saved under: A, B")
        precondition(catalog.text("com.example.app", language: .english) == "com.example.app")
        precondition(catalog.text("user@example.com", language: .english) == "user@example.com")
        precondition(catalog.text("unknown technical diagnostic/123", language: .english) == "unknown technical diagnostic/123")
        let sample = "未绑定"
        precondition(catalog.text(sample, language: .english) == "Unassigned")
        precondition(catalog.text(sample, language: .chinese) == sample, "Language switch polluted cached text")
        let suiteName = "local.ipadecrypt.tests.localization." + UUID().uuidString
        let isolated = UserDefaults(suiteName: suiteName)!
        defer { isolated.removePersistentDomain(forName: suiteName) }
        let globalLanguages = InterfaceLanguage.systemPreferredLanguages
        InterfaceLanguage.english.save(to: isolated)
        precondition(InterfaceLanguage.load(from: isolated) == .english)
        precondition(isolated.persistentDomain(forName: suiteName)?["AppleLanguages"] as? [String] == ["en"])
        func checkRestoredInNewProcess(_ language: InterfaceLanguage) throws {
            let reader = Process()
            reader.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
            reader.arguments = ["--read-preference", suiteName, language.rawValue]
            try reader.run(); reader.waitUntilExit()
            precondition(reader.terminationStatus == 0)
        }
        try checkRestoredInNewProcess(.english)
        InterfaceLanguage.system.save(to: isolated)
        try checkRestoredInNewProcess(.system)
        precondition(InterfaceLanguage.load(from: isolated) == .system)
        precondition(isolated.persistentDomain(forName: suiteName)?["AppleLanguages"] == nil)
        precondition(InterfaceLanguage.systemPreferredLanguages == globalLanguages, "App override changed system language")
        let defaults = UserDefaults.standard
        let previous = defaults.object(forKey: InterfaceLanguage.preferenceKey)
        defer { if let previous { defaults.set(previous, forKey: InterfaceLanguage.preferenceKey) } else { defaults.removeObject(forKey: InterfaceLanguage.preferenceKey) } }
        defaults.set("en", forKey: InterfaceLanguage.preferenceKey)
        precondition(InterfaceLanguage.saved == .english)
        defaults.set("zh-Hans", forKey: InterfaceLanguage.preferenceKey)
        precondition(InterfaceLanguage.saved == .chinese)
        defaults.set("unsupported", forKey: InterfaceLanguage.preferenceKey)
        precondition(InterfaceLanguage.saved == .system)
        print("PASS localization: \(entries.count) translations, placeholders, dynamic errors, opaque identifiers, Chinese/English cache isolation, system fallback and preference persistence")
    }
}
