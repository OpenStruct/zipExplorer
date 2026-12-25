# Contributing

Issues and pull requests are welcome.

1. `brew install xcodegen && xcodegen generate`
2. Make your change. Keep archive logic in `ArchiveReader`/`ArchiveWriter` and cover it with a test in `ZipExplorerTests/` (fixtures live in `ZipExplorerTests/Fixtures`; their password is `secret`).
3. `xcodebuild test -scheme ZipExplorer -destination 'platform=macOS' CODE_SIGN_IDENTITY=-`

`ZipExplorer.xcodeproj`, the `Info.plist` files and the extension's entitlements are generated from `project.yml`; edit that instead.
