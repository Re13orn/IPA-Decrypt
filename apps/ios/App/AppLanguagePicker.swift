import SwiftUI

final class InterfaceLanguagePreferences: ObservableObject {
    static let shared = InterfaceLanguagePreferences()
    @Published var selection: InterfaceLanguage {
        didSet { selection.save() }
    }
    private var localeObserver: NSObjectProtocol?
    var locale: Locale { selection.locale }
    private init() {
        selection = .saved
        localeObserver = NotificationCenter.default.addObserver(forName: NSLocale.currentLocaleDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.objectWillChange.send()
        }
    }
    deinit { if let localeObserver { NotificationCenter.default.removeObserver(localeObserver) } }
}

struct AppLanguagePicker: View {
    @ObservedObject private var language = InterfaceLanguagePreferences.shared
    var body: some View {
        Section {
            Picker(L10n.text("界面语言"), selection: $language.selection) {
                Text(L10n.text("跟随系统")).tag(InterfaceLanguage.system)
                Text("简体中文").tag(InterfaceLanguage.chinese)
                Text("English").tag(InterfaceLanguage.english)
                Text("Español").tag(InterfaceLanguage.spanish)
            }.pickerStyle(.menu)
        } footer: {
            Text(L10n.text("语言设置立即生效，不改变商店地区。系统菜单与窗口将在重新打开 App 后更新。"))
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

/// List/ForEach can retain row builders when their data has not changed. This
/// scope gives each row a language dependency without changing its identity or
/// resetting interactive state.
struct LocalizedScope<Content: View>: View {
    @ObservedObject private var language = InterfaceLanguagePreferences.shared
    @ViewBuilder let content: () -> Content
    var body: some View {
        let _ = language.selection
        content()
    }
}
