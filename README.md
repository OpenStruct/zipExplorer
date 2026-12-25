<p align="center"><img src="docs/icon-512.png" width="128" alt="zipExplorer icon"></p>

<h1 align="center">zipExplorer</h1>

<p align="center"><b>Open the zip your Mac says it can't.</b><br>
A free, open-source macOS app for password-protected zip files (AES-256 and ZipCrypto), 7z, RAR and tar.gz.<br>
Browse and preview before you extract, and make encrypted zips of your own.</p>

<p align="center">
  <a href="https://github.com/OpenStruct/zipExplorer/releases/latest/download/zipExplorer.dmg"><b>Download for Mac</b></a> ·
  <a href="https://openstruct.github.io/zipExplorer/">Website</a> ·
  <a href="CHANGELOG.md">Changelog</a>
</p>

![zipExplorer browsing an archive](docs/screenshot-browse.png)

## Why

The Mac's built-in Archive Utility only understands ZipCrypto. Zips made with 7-Zip, WinZip, WinRAR and most Windows tools use **AES-256**, so Archive Utility fails with "Unable to expand" even when you have the right password. zipExplorer opens both.

## Features

- **Password-protected zips:** AES-256, AES-128 and ZipCrypto. The password is checked before anything is shown, kept only in memory, and forgotten when you lock (⌘L), close or quit.
- **Browse before you extract:** a folder tree with sizes. Select a file to preview it with Quick Look.
- **Extract what you need:** selected items (⌘E) or everything into a new folder (⇧⌘E).
- **Create encrypted zips:** ⌘N, drop files on the window or the Dock icon, or use Finder's right-click menu. AES-256 by default, with a password strength meter.
- **More formats:** 7z, RAR, tar, tar.gz/tgz, tar.bz2, tar.xz, gz, bz2, xz, ISO, cpio, xar, cab, lzh.
- **Finder integration:** press space on an archive for a Quick Look list of its contents (encrypted zips included). Right-click for **Open in zipExplorer** and **Compress with Password**.
- **Automatic updates** through [Sparkle](https://sparkle-project.org), verified with an EdDSA signature.

Not supported yet: password-protected 7z and RAR archives, and zips whose file *names* are encrypted.

## Install

Download **zipExplorer.dmg** from the [latest release](https://github.com/OpenStruct/zipExplorer/releases/latest), open it and drag zipExplorer to Applications.

Or with Homebrew:

```sh
brew tap openstruct/tap
brew trust --cask openstruct/tap/zipexplorer   # Homebrew asks you to trust casks from third-party taps
brew install --cask zipexplorer
```

Requires macOS 14 Sonoma or later, on Apple silicon or Intel.

> Until releases are notarized by Apple, macOS may say it can't verify the developer the first time. Open **System Settings → Privacy & Security** and choose **Open Anyway**.

## Safety

- No account, analytics or uploads. The only network request is the optional Sparkle update check against `openstruct.github.io`.
- Archive entries that would write outside the destination (`../` or absolute paths) and symlinks are never extracted.
- Previews are decrypted into a private temporary folder (mode 700) that's removed on lock, close and quit.

## Build from source

You need Xcode 16+ and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```sh
brew install xcodegen
git clone https://github.com/OpenStruct/zipExplorer.git && cd zipExplorer
xcodegen generate
xcodebuild -scheme ZipExplorer -configuration Release -derivedDataPath build build \
  CODE_SIGN_IDENTITY=-        # ad-hoc; omit to sign with your own Apple Development certificate
open build/Build/Products/Release/zipExplorer.app
```

Run the tests with `xcodebuild test -scheme ZipExplorer -destination 'platform=macOS' CODE_SIGN_IDENTITY=-`.

### How it works

zipExplorer uses the **libarchive** that ships with macOS (`/usr/lib/libarchive.2.dylib`) for reading every format and for writing AES zips. The macOS SDK includes the library but not its headers, so `ZipExplorer/ArchiveBridge.h` declares the small part of libarchive's stable C API the app uses. There are no third-party dependencies besides Sparkle.

| Path | What it is |
| --- | --- |
| `ZipExplorer/ArchiveReader.swift` | Listing, password check, extraction, path-safety rules |
| `ZipExplorer/ArchiveWriter.swift` | Creating zips (AES-256, ZipCrypto, none) |
| `ZipExplorer/ExplorerModel.swift` | App state: open, unlock, preview, extract, compress |
| `ZipExplorer/FinderServices.swift` | Finder right-click services |
| `ZipExplorerQuickLook/` | Quick Look extension for Finder previews |
| `docs/` | The website (GitHub Pages) and Sparkle `appcast.xml` |
| `.github/workflows/release.yml` | Tag `vX.Y.Z` → sign, notarize, DMG, GitHub release, appcast, Homebrew cask |

## Releasing

1. Add a section for the version to `CHANGELOG.md`.
2. `git tag v1.1.0 && git push origin v1.1.0`

The release workflow signs and notarizes when the Developer ID secrets are set (listed at the top of `release.yml`); otherwise it publishes an ad-hoc signed build.

## License

[MIT](LICENSE) © OpenStruct
