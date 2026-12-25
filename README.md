# AppShelf

AppShelf is a local SwiftUI Mac app for keeping a library of trusted Xcode projects and installing their iOS apps to a paired iPhone you select.

## What it does

- Remembers Xcode projects and workspaces without copying or editing their source.
- Requires explicit trust before building projects that may run Xcode build scripts.
- Lets you choose a paired iPhone, then build, install, open, and renew an app through Xcode's tools.
- Shows signing expiry from the built artifact and keeps provenance for the installs AppShelf completes.
- Stores project settings, operation results, and redacted failure logs locally on the Mac.

AppShelf uses Xcode-managed signing credentials. It does not store Apple passwords or private keys. The approved scope permits removal of one user-selected app only after Apple reports the free-account app limit during Build & Install or Renew & Install. Automatic slot swapping and cloud sync are not included. Read the specification before using hardware operations.

## Requirements

- macOS 26 or later.
- Xcode with its command line tools selected.
- An iPhone paired with this Mac and available to `xcrun devicectl`.
- An iOS Xcode project with a shared scheme that builds one iPhone app target.
- Signing configured for that project in Xcode.

## Build and test

From the repository root:

```sh
xcodebuild -project AppShelf.xcodeproj -scheme AppShelf \
  -destination 'platform=macOS' \
  -derivedDataPath /tmp/AppShelf-MacApp/DerivedData build

xcodebuild -project AppShelf.xcodeproj -scheme AppShelf \
  -destination 'platform=macOS' \
  -derivedDataPath /tmp/AppShelf-MacApp/DerivedData test
```

## Documentation

- [Approved Mac app specification](docs/mac-app-spec.md)
- [Implementation plan](docs/superpowers/plans/2026-12-03-mac-app.md)
- [Usage guide](docs/mac-app-usage.md)
- [Validation record](docs/mac-app-validation.md)
- [Discovery files](discovery/README.md)

`milestone-zero/` contains the disposable HardwareSample app and its hardware validation record. Select your Personal Team in Xcode when signing locally; the project does not include a Team ID.
