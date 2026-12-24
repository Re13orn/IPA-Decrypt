# Installation

[English](INSTALLATION.md) · [简体中文](../INSTALLATION.md)

## Choose your platform

| Platform | Version | Download | Requirements |
| --- | --- | --- | --- |
| macOS | 1.2.7 | [Apple Silicon DMG](https://github.com/Re13orn/IPA-Decrypt/releases/download/v1.2.8/IPA-Decrypt-macOS-1.2.7-arm64.dmg) | Apple Silicon · macOS 15+ |
| iOS | 1.1.6 | [Unsigned IPA](https://github.com/Re13orn/IPA-Decrypt/releases/download/v1.2.8/IPA-Decrypt-iOS-1.1.6-unsigned.ipa) | iOS 16+ · valid signing required |

The apps have independent version numbers. Release `v1.2.8` shows real App version/build metadata plus original IPA size and full SHA-256 in processing history, and improves App detail actions and busy-state feedback.

## Verify downloads

Download the asset and its release's `SHA256SUMS`. To verify a single file from a release that contains several assets:

```sh
# Run in the download directory, with the checksum file for this release.
grep 'IPA-Decrypt-macOS-1.2.7-arm64.dmg$' SHA256SUMS | shasum -a 256 -c -
```

For iOS, use the checksum file from `v1.2.8` and select `IPA-Decrypt-iOS-1.1.6-unsigned.ipa` instead.

## macOS

1. Open the DMG and drag **IPA 解密.app** to **Applications**.
2. When updating, quit the app before replacing it.
3. Launch it from Applications. Add an App Store or TestFlight account when needed; searching the App Store does not require login.

The app is ad-hoc signed and **not notarized**. Follow [Apple's instructions for opening apps from identified and unidentified developers](https://support.apple.com/en-us/102445) after verifying the download and its source. Signing verification and Gatekeeper approval are separate checks.

The package includes Python, USB helpers, and the pinned Store proof engine. Apple authentication, device registration, and downloads require network access.

## iOS

The release IPA is an unsigned device build. Sign it with a certificate and provisioning method valid for your device, then install it using your signing tool. A download link alone is not an App Store or TestFlight invitation for IPA Decrypt.

## Interface language

Choose English, Simplified Chinese, or System Default in **Mac Settings (⌘,)** or **iOS Apple Account → Interface Language**. App-owned UI updates immediately without resetting input, account selection, Store region, or tasks. Native menus and dialogs use the saved language after reopening the app.

## First use

- Choose an App Store or TestFlight account for downloads. Each service retains its own selection.
- Prepare matching credentials using the [credential guide](CREDENTIALS.md).
- Download or import an IPA, then open its processing record to view the result and export files.
- If iOS file selection is unavailable, the credential importer also accepts a 32-character hex value.

## Store proof runtime diagnostics

Mac 1.0.9 includes Unicorn 2.1.4 and verifies both its archive and library hashes. Its first initialization does not need to download the engine.

| Diagnostic | Next step |
| --- | --- |
| `login/runtime-bundle-missing` / `login/runtime-bundle-invalid` | Download and verify the package again; replace the complete app after quitting it. |
| `login/runtime-cache-write` | Check available storage and your user cache directory's write permissions. |
| `login/unicorn-link`, `login/unicorn-execution`, or `login/unicorn-executable-memory` | Report the full diagnostic, app version, chip, and macOS version for loading/execution investigation. |

See [known issues](KNOWN_ISSUES.md) for session failures and other limitations. Keep passwords, verification codes, session files, and real credentials out of reports.

## iOS App Store engine requirements

iOS 1.1.6 (build 16) uses the TCI interpreter for the native App Store engine, avoiding dynamic executable-memory allocation. Its seven pinned native resource files are bundled and verified, so first sign-in no longer extracts them from a restore image on the device. Apple authentication still needs a network connection.

The supported container environment is the maintained iAppVM project. iAppVM is based on LiveContainer, but compatibility does not extend to upstream LiveContainer or other forks.

The maintainer confirmed successful sign-in in iAppVM. The original TrollStore / iOS 17.0 and LCSign device configurations reported in issues #4 and #3 still need retesting; full download and decryption acceptance is separate.

`login/unicorn-executable-memory` applies to older JIT builds: update to iOS 1.1.6 first. `login/assets-bundle-*` identifies missing, corrupt or unreadable installation resources. SAP diagnostics distinguish runtime startup, initialization, service exchange and signing. Include the complete diagnostic code and installation method in reports, without passwords, verification codes or credentials.

Local IPA import, credential matching and decryption remain available independently of this login engine.
