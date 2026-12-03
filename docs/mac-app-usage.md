# AppShelf for Mac

AppShelf keeps a local library of Xcode projects, lets you choose a paired iPhone, and builds and installs a project's iOS app in place. It can also open the last app installation verified by AppShelf.

## Requirements

- macOS 26 or later and Xcode with its command line tools selected.
- An iPhone paired with this Mac in Xcode and available to `xcrun devicectl`.
- An iOS project or workspace with a shared scheme that builds exactly one iPhone app target.
- The Apple account and signing settings configured for that project in Xcode.

## Add and trust a project

Choose **Add Project…** and select an `.xcodeproj` or `.xcworkspace`. AppShelf does not copy or edit the source project. Project details show the detected scheme, configuration, project team when available, and the source location. If the location has moved, choose **Locate Project…** and select the project again. A project with no eligible app scheme or multiple app targets needs to be corrected in Xcode.

Before the first build, open **Project Details…** and acknowledge the build-script warning. Xcode projects can run scripts on this Mac during a build. Review and trust the source before enabling builds.

## Choose a device and run

Choose a paired iPhone in the device selector and use **Refresh** before an operation. AppShelf displays the latest observed connection and its timestamp; after a refresh error, that state is stale. **Open** launches the last AppShelf-verified install. **Build & Install** builds, checks signing data, installs in place, verifies the installed bundle, and launches it. **Renew & Install** follows the same path and reports whether the profile expiry changed. Cancel remains available during an active build or install workflow; a stopped build does not proceed to installation.

## Expiry and installation records

The exact profile expiry is shown with a countdown. AppShelf checks the app and embedded app extensions and reports the earliest expiry. Missing signing information is shown as **Unknown**; dates at or before now are **Expired**. Expiry is read from the signed build artifact, not inferred from a device app name or bundle ID.

The installation details refer to AppShelf's last verified install and launch, including its device, artifact digest, and observation time. A matching bundle ID or version does not prove that an app still has those exact bytes: an external same-ID replacement may not be detectable. AppShelf does not offer uninstall, slot swapping, backup, or restore actions.

## Local data and diagnostics

The versioned project library, bookmarks, project settings, device selection, and last operation are stored in `~/Library/Application Support/AppShelf/library.json`. Per-project DerivedData is stored under `~/Library/Application Support/AppShelf/DerivedData/`; failure diagnostics are under `~/Library/Application Support/AppShelf/Logs/`. AppShelf preserves an unreadable or unsupported library instead of replacing it. Use **Show Log** after a failed operation to reveal its local diagnostic file.

## Build, test, and run

From the repository root:

```sh
xcodebuild -project AppShelf.xcodeproj -scheme AppShelf \
  -destination 'platform=macOS' \
  -derivedDataPath /tmp/AppShelf-MacApp/DerivedData build

xcodebuild -project AppShelf.xcodeproj -scheme AppShelf \
  -destination 'platform=macOS' \
  -derivedDataPath /tmp/AppShelf-MacApp/DerivedData test

open /tmp/AppShelf-MacApp/DerivedData/Build/Products/Debug/AppShelf.app
```
