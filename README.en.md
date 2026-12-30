# Password Merge Assistant (密码合并助手)

[简体中文](README.md) | English

An offline, native macOS app that compares your Google Chrome and Apple iCloud (Passwords app) passwords, removes duplicates, helps you resolve conflicts, and generates a CSV you can import into Apple Passwords.

> The app's interface and detailed guide are in Simplified Chinese only.

![Side-by-side view of a password conflict](文档/图片/conflict.jpg)

*All data in the screenshots is fictional.*

## What it does

- Imports CSV files exported from Chrome and Apple Passwords, by file picker or drag and drop
- Sorts accounts into exact duplicates, Chrome only, iCloud only, password conflicts, duplicates within one manager, and possible matches
- Shows conflicts side by side, so you can keep iCloud, use Chrome, keep both, or decide later, with undo
- Can jump to the next undecided account after each choice, for working through many conflicts
- Checks for missing records and duplicates before export, then reads the file back to verify it
- Lists the changes that a CSV import cannot make, so you can do them by hand

**It doesn't guess.** The app never decides which password is newer and never merges `www.` or subdomains automatically. Rows it can't read safely are listed, not silently skipped.

## Security design

- **Network blocked by the system:** the app runs in the App Sandbox. Its only other permission is to read and write files you choose
- **In memory only:** account data is never written to logs, caches or databases, and is gone when you quit
- **Passwords hidden by default:** they appear only when you click, and are never copied automatically
- **Originals untouched:** the app doesn't access the keychain or browser databases, and refuses to overwrite the files you imported
- **No third-party dependencies**

You can check the permissions yourself after building:

```bash
codesign -d --entitlements - 密码合并助手.app
```

See the [security notes](文档/3-安全审计说明.md) (in Chinese) for details, including **what the app cannot guarantee**. For example, macOS and Swift offer no way to guarantee that passwords are fully erased from memory.

## Download

If you don't want to build it yourself, get `PasswordMerge-1.1-arm64.zip` from [Releases](https://github.com/Hsu9ar/chrome-icloud-password-merge/releases/latest). It contains the app, the Chinese guide and the fictional sample data. You need an Apple silicon Mac and macOS 15 or later.

The app is not notarized by Apple, so macOS blocks it the first time you open it:

1. Double-click the app once. When the warning appears, click Done, not Move to Trash.
2. Open System Settings > Privacy & Security, scroll down to the message about this app, and click Open Anyway.

Only do this if you downloaded the file from this project's Releases page and its checksum matches. If you'd rather not, build from source.

```bash
shasum -a 256 ~/Downloads/PasswordMerge-1.1-arm64.zip
```

The result should match the SHA-256 on the release page.

## Build

You need an Apple silicon Mac, macOS 15 or later, and Apple's Command Line Tools (`xcode-select --install`).

```bash
git clone https://github.com/Hsu9ar/chrome-icloud-password-merge.git
```

```bash
cd chrome-icloud-password-merge && ./源代码/build.sh
```

The script runs all tests and creates `密码合并助手.app` in the project folder. Double-click it to open.

With only the Command Line Tools installed, you need the macOS 26 SDK or earlier. SwiftUI in the macOS 27 SDK requires the full Xcode.

## Use

1. Export your passwords from Chrome (`chrome://password-manager/settings`) and from Apple Passwords (File menu). Save both to a local folder that isn't synced.
2. Disconnect from the internet and open the app. Drop the Chrome file on the left and the iCloud file on the right.
3. Work through the first sidebar section, which holds the accounts that need a decision. The buttons are 保留 iCloud (keep iCloud), 采用 Chrome (use Chrome), 两条均保留 (keep both) and 暂不处理 (decide later).
4. Open 检查与导出 (Check and Export), review the accounts, and export the CSV.
5. Before importing real data, import `虚构测试数据/虚构-试导入Apple.csv` into Apple Passwords. It holds two fictional accounts. Check them, then delete them.
6. Import your exported CSV, then work through 人工清单 (the manual list).
7. Delete every CSV and empty the Trash.

You can try the app first with the [fictional sample data](虚构测试数据/).

## Known limitations

- Apple's CSV import [doesn't replace existing passwords](https://support.apple.com/guide/passwords/mchl2f1a184c/mac), so accounts set to "use Chrome" must be updated by hand
- The exported file was not tested against a real Apple Passwords library during development, so do the trial import first
- Passkeys, "Sign in with Google / Apple" and credit cards can't be migrated
- The app is not notarized by Apple, so you have to allow it manually the first time

The [test results](文档/2-测试结果.md) (in Chinese) list what was and wasn't tested.

## About

The code was written with [Claude Code](https://claude.com/claude-code) and has not had a third-party security audit. Assess it yourself before using real passwords, and keep a backup of your existing ones.

Issues are welcome, but **please don't upload real passwords, CSV files, or screenshots that show account details**.

This project is not affiliated with Google or Apple. Released under the [MIT License](LICENSE).
