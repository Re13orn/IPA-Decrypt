# IPA Decrypt · macOS 1.2.4 / iOS 1.1.3

This release fixes the contradictory “license required” and “license already exists” state shown when retrying a free App Store download.

## macOS 1.2.4 (build 16)

- Treat Apple `5002 / license-exists` during license acquisition as a successful reusable entitlement instead of an error.
- Continue from a historical license-required failure into download preparation without leaving an error alert on screen.
- Preserve the existing behavior for genuinely missing licenses and `license-conflict` responses.
- Add a focused regression for the three license states.

## iOS 1.1.3 (build 13)

- Apply the same `license-exists` handling to the iOS acquisition and retry flow.
- Continue the original failed download after Apple confirms that the current account already owns the app.
- Keep Chinese and English feedback aligned with the actual outcome.

## Why

The original failed record correctly stored the earlier `license required` response. A later acquisition request, however, returned Apple `5002`, indicating that the license existed by then. The app previously surfaced those two states together. The revised flow accepts the newer, authoritative response and continues the retry.

## Validation

- `bash scripts/test.sh`
- 975 English translations with localization coverage and dynamic template checks
- macOS Release build and launch smoke test
- iOS device Release and simulator builds
- GitHub Source checks passed on commit `5145646`

## 中文

本版本修复免费 App 下载重试时同时出现“没有授权”和“已经拥有许可证”的矛盾状态。Apple 返回 `5002 / license-exists` 时，现在会视为许可证已可复用并继续原下载。真正缺少许可证以及许可证冲突仍按错误处理。

## Downloads / 下载

- `IPA-Decrypt-macOS-1.2.4-arm64.dmg` · Apple Silicon · macOS 15+. Ad-hoc signed and not notarized.
- `IPA-Decrypt-iOS-1.1.3-unsigned.ipa` · iOS 16+. Sign with a method supported by your device before installation.
- `IPA-Decrypt-source.zip` · Source preparation archive. Generated runtime resources must be prepared as described in the build guide.
- `SHA256SUMS` · SHA-256 checksums for all release assets.

The iOS package remains unsigned. macOS uses an ad-hoc signature and requires the standard Gatekeeper confirmation documented in the installation guide.
