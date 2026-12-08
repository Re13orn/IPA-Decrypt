# IPA Decrypt · macOS 1.2.3 / iOS 1.1.2

This release removes the remaining Chinese fragments from English dynamic UI and aligns both platform packages on the completed localization fix.

## macOS 1.2.3 (build 15)

- Replace concatenated Chinese prefixes and suffixes with complete localized templates across account management, queue status, license extraction and completion messages.
- Translate multi-sentence dynamic status and error text one sentence at a time.
- Use the current locale's `ListFormatter` for account, language and app lists.
- Add explicit localized cancel actions to app-owned confirmation dialogs so every button follows the selected interface language.
- Verify Chinese and English switching in account management, device extraction, local Mac model extraction and FairPlay credential management. Reopen the app to synchronize native menus and window dialogs.

## iOS 1.1.2 (build 12)

- Apply the same complete-template and locale-aware list handling to the iOS account, history, credential and extraction interfaces.
- Restore the selected language after relaunch, including the iPhone and iPad account sheet and app-owned confirmation actions.
- Verify Chinese and English switching on an iPhone 17 simulator. App-owned UI strings update immediately.

## Validation

- `bash scripts/test.sh`
- 973 English translations with placeholder, cache-isolation and dynamic-status regressions
- macOS Release build, ad-hoc signature and installation-bundle checks
- iOS device Release and iPhone simulator builds
- Manual Chinese and English switching on macOS and iOS
- GitHub Source checks passed on commit `8514730`

## 中文

本版本清理英语界面中剩余的动态中文片段，并将 macOS 与 iOS 同步到完整的中英文双语实现。账户管理、任务队列、许可证提取、完成提示、多句状态及列表分隔均使用完整翻译模板。应用内确认框的按钮会跟随界面语言，重新打开应用后系统菜单和窗口同步为所选语言。

## Downloads / 下载

- `IPA-Decrypt-macOS-1.2.3-arm64.dmg` · Apple Silicon · macOS 15+. Ad-hoc signed and not notarized.
- `IPA-Decrypt-iOS-1.1.2-unsigned.ipa` · iOS 16+. Sign with a method supported by your device before installation.
- `IPA-Decrypt-source.zip` · Source preparation archive. Generated runtime resources must be prepared as described in the build guide.
- `SHA256SUMS` · SHA-256 checksums for all release assets.

The iOS package remains unsigned. macOS uses an ad-hoc signature and requires the standard Gatekeeper confirmation documented in the installation guide.
