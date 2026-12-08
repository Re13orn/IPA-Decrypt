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
        let japaneseURL = URL(fileURLWithPath: CommandLine.arguments[2])
        let japaneseEntries = try JSONDecoder().decode([String: String].self, from: Data(contentsOf: japaneseURL))
        precondition(entries.count >= 900)
        precondition(Set(entries.keys) == Set(japaneseEntries.keys))
        let catalog = LocalizationCatalog(translations: entries, japaneseTranslations: japaneseEntries)
        let token = try NSRegularExpression(pattern: #"\{\d+\}"#)
        for (source, translated) in entries {
            precondition(!translated.isEmpty)
            precondition(!translated.unicodeScalars.contains { (0x4e00...0x9fff).contains($0.value) }, source)
            let japanese = japaneseEntries[source]!
            precondition(!japanese.isEmpty)
            func tokens(_ s: String) -> Set<String> {
                Set(token.matches(in: s, range: NSRange(s.startIndex..., in: s)).map { (s as NSString).substring(with: $0.range) })
            }
            precondition(tokens(source) == tokens(translated), source)
            precondition(tokens(source) == tokens(japanese), source)
            precondition(catalog.text(source, language: .english) == translated, source)
            precondition(catalog.text(source, language: .japanese) == japanese, source)
            precondition(catalog.text(source, language: .chinese) == source, source)
        }
        for (source, _) in entries where source.contains("{0}") {
            let values = ["SyntheticApp", "17", "com.example.item", "value"]
            let rendered = catalog.format(source, values: values, language: .chinese)
            let expected = catalog.format(source, values: values, language: .english)
            precondition(catalog.text(rendered, language: .english) == expected, "Dynamic template mismatch: \(source)")
            let expectedJapanese = catalog.format(source, values: values, language: .japanese)
            precondition(catalog.text(rendered, language: .japanese) == expectedJapanese, "Japanese dynamic template mismatch: \(source)")
        }
        precondition(InterfaceLanguage.system.resolved(preferredLanguages: ["zh-Hans-CN"]) == .chinese)
        precondition(InterfaceLanguage.system.resolved(preferredLanguages: ["ja-JP"]) == .japanese)
        precondition(InterfaceLanguage.system.resolved(preferredLanguages: ["fr-FR", "ja-JP"]) == .japanese)
        precondition(InterfaceLanguage.system.resolved(preferredLanguages: ["fr-FR", "en-GB", "ja-JP"]) == .english)
        precondition(InterfaceLanguage.system.resolved(preferredLanguages: ["en-GB"]) == .english)
        precondition(InterfaceLanguage.system.resolved(preferredLanguages: ["fr-FR"]) == .english)
        precondition(InterfaceLanguage.chinese.resolved(preferredLanguages: ["en"]) == .chinese)
        precondition(InterfaceLanguage.english.resolved(preferredLanguages: ["zh"]) == .english)
        precondition(catalog.text("下载中", language: .english) == "Downloading")
        precondition(catalog.text("下载中", language: .japanese) == "ダウンロード中")
        precondition(catalog.text("已保存 12 个凭据", language: .english) == "Saved credentials: 12")
        precondition(catalog.text("FairPlay 凭据与此 IPA 的许可证不匹配。\n诊断：license/test HTTP 403", language: .english) == "The FairPlay credential does not match this IPA's license.\nDiagnostic: license/test HTTP 403")
        precondition(catalog.format("“{0}” · {1} 个结果", values: ["测试 App {1}", "12"], language: .english) == "“测试 App {1}” · Results: 12")
        precondition(catalog.format("添加 {0} 账户", values: ["App Store"], language: .english) == "Add App Store Account")
        precondition(catalog.format("等待切换到 {0}", values: ["test@example.com"], language: .english) == "Waiting to switch to test@example.com")
        precondition(catalog.format("相同内容也保存在：{0}", values: ["A, B"], language: .english) == "Identical content is also saved under: A, B")
        precondition(catalog.format("{0} 账户", values: ["App Store"], language: .english) == "App Store Account")
        precondition(catalog.format("登录 {0}", values: ["App Store"], language: .english) == "Sign in to App Store")
        precondition(catalog.text("App Store 账户已登录。", language: .english) == "App Store account signed in.")
        precondition(catalog.text("已获取 “Example App” 的免费授权。", language: .english) == "Acquired the free license for “Example App”.")
        precondition(catalog.text("已导出 “Example.ipa”。", language: .english) == "Exported “Example.ipa”.")
        precondition(catalog.text("正在提取 Example App · 已确认 3 个不同凭据", language: .english) == "Extracting Example App · Distinct credentials confirmed: 3")
        precondition(catalog.text("已验证所选许可证；触发 App：Example。已保存至目标下载账户。", language: .english) == "Selected license verified. Trigger app: Example. Saved to the target download account.")
        precondition(catalog.text("批量处理结束。已确认 2 个不同凭据；未完成 1 条，暂不支持 0 条。本次未保存凭据。", language: .english) == "Batch processing finished. Distinct credentials confirmed: 2; incomplete: 1; unsupported: 0. No credential was saved this time.")
        precondition(catalog.format("{0} → 解密", values: [catalog.text("App Store 下载", language: .english)], language: .english) == "App Store download → Decrypt")
        precondition(catalog.format("下载记录及许可证校验匹配：{0}", values: ["A, B"], language: .english) == "Download record and verified license match: A, B")
        precondition(catalog.format("自动登录未完成：{0} 请在 Apple 账户中重新登录。", values: [catalog.text("操作已取消。", language: .english)], language: .english) == "Automatic sign-in incomplete: Operation cancelled. Sign in again in Apple Accounts.")
        precondition(catalog.text("com.example.app", language: .english) == "com.example.app")
        precondition(catalog.text("user@example.com", language: .english) == "user@example.com")
        precondition(catalog.text("unknown technical diagnostic/123", language: .english) == "unknown technical diagnostic/123")
        let sample = "未绑定"
        precondition(catalog.text(sample, language: .english) == "Unassigned")
        precondition(catalog.text(sample, language: .chinese) == sample, "Language switch polluted cached text")
        precondition(catalog.text(sample, language: .japanese) == japaneseEntries[sample], "Language switch polluted Japanese cache")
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
        defaults.set("ja", forKey: InterfaceLanguage.preferenceKey)
        precondition(InterfaceLanguage.saved == .japanese)
        defaults.set("unsupported", forKey: InterfaceLanguage.preferenceKey)
        precondition(InterfaceLanguage.saved == .system)
        print("PASS localization: \(entries.count) English and Japanese translations, placeholders, dynamic errors, opaque identifiers, language cache isolation, system fallback and preference persistence")
    }
}
