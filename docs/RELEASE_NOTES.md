# IPA Decrypt · macOS 1.2.7 / iOS 1.1.6

This release makes Processing History easier to verify and improves App detail interactions on macOS and iOS.

## macOS 1.2.7 (build 19)

- Show the real App version and build number read from each IPA's `Info.plist` in Processing History. The values apply to App Store, TestFlight, historical-version and local-import records, persist across launches, backfill legacy records, and can be searched.
- Show the saved original IPA's actual file size and full SHA-256 digest in each history record. The digest is computed in streaming chunks on a background task, stored with the record, and backfilled for older records without rereading entire packages on every refresh.
- Promote sharing the App Store link to a standalone button in App details and make version selection an explicit bordered button.
- Report a clear waiting message when version selection or download is requested while another task is active, instead of ignoring the action.
- Simplify Processing History actions: Web Sharing now opens one options sheet with an optional **Remove App Store account metadata** toggle, and the remaining menu items are grouped with clearer names for decrypted/original files, FairPlay credentials, and download-account settings.
- Paginate Processing History with 5, 10, 20, or 30 records per page and previous/next navigation. Extract and cache each app's real icon from the saved IPA, backfill older records on launch, and fall back to store artwork or a muted initial tile only when no standalone icon file is available. Show status, source, version, download account, and original-package size as lightweight wrapping tags with restrained accent colors, use a muted slate-blue for primary history actions, and present the full selectable SHA-256 in a subtle code-style container.

## iOS 1.1.6 (build 16)

- Show the real App version and build number from the IPA in Processing History and include them in search.
- Show original IPA size and full SHA-256 for downloaded and imported packages, backed by the same persistent streaming digest as macOS.
- Apply the App detail share and version-selection button treatments from the Mac client.
- Report when the processing queue is busy before starting another version-selection or download request.
- Paginate Processing History with 5, 10, 20, or 30 records per page. Extract and cache the real app icon from each saved IPA, backfill older records, and use a muted initial tile only when no standalone icon is available, with lightweight wrapping metadata tags and a subtle code-style container for the full selectable SHA-256.

## Why

Release names and store metadata are not enough to identify which build is stored locally. Reading version data from each package and showing its actual size and SHA-256 makes it possible to distinguish versions, compare packages and verify evidence directly from Processing History.

## Validation

- macOS and iOS Release builds pass.
- The offline Swift suite covers legacy-record migration, persistent package-digest round trips, streaming SHA-256 computation across a chunk boundary, icon selection from IPA metadata, localization coverage, and existing FairPlay and queue behavior.
- Existing local history was verified with all 10 cached 120×120 icons, 10/10 independently recomputed SHA-256 matches, and live pagination checks at 5 and 10 rows per page.
- Packaged macOS startup, offline helper checks and DMG verification pass.
- The unsigned iOS device package passes installation-resource and platform checks.
- Release source, dependency-lock and installation checks pass.

## 中文

本次更新改进了两端处理记录与应用详情的使用体验。

- 处理记录显示从 IPA `Info.plist` 读取的真实 App 版本与构建号，并支持搜索和旧记录自动补齐。
- 已下载或导入的原始 IPA 在处理记录中显示实际大小与完整 SHA-256；摘要后台流式计算并持久化，刷新列表不会重复读取整个安装包。
- 应用详情将商店链接分享提升为独立按钮，并将选择版本改为明确的按钮。
- 其他任务占用队列时，选择版本或下载会提示等待，不再无响应。
- 精简 macOS 处理记录的“更多操作”菜单：网页分享合并为单一入口，可在弹窗中选择移除 App Store 账户信息；同时按用途分组，并明确区分解密包、原包、FairPlay 凭据与下载账户设置。
- 处理记录新增每页 5／10／20／30 条分页与翻页；从原始 IPA 提取并缓存真实 App 图标，旧记录启动后自动补齐，缺少独立图标时回退商店图标或低饱和首字母图标；元数据采用弱化配色的轻量标签，主操作按钮改为低饱和灰蓝，完整 SHA-256 放在低对比代码块中并可选择复制。

## Downloads / 下载

- `IPA-Decrypt-macOS-1.2.7-arm64.dmg` · Apple Silicon · macOS 15+. Ad-hoc signed and not notarized.
- `IPA-Decrypt-iOS-1.1.6-unsigned.ipa` · iOS 16+. Sign with a method supported by your device before installation.
- `IPA-Decrypt-source.zip` · Source preparation archive. Generated runtime resources must be prepared as described in the build guide.
- `SHA256SUMS` · SHA-256 checksums for all release assets.

The iOS package is unsigned. macOS uses an ad-hoc signature and requires the standard Gatekeeper confirmation documented in the installation guide.
