# AppShelf for Mac

AppShelf keeps a local library of Xcode projects, lets you choose a paired iPhone, and builds and installs a project's iOS app in place. It can also open the app from the last installation AppShelf completed.

## Requirements

- macOS 26 or later and Xcode with its command line tools selected.
- An iPhone paired with this Mac in Xcode and available to `xcrun devicectl`.
- An iOS project or workspace with a shared scheme that builds exactly one iPhone app target.
- The Apple account and signing settings configured for that project in Xcode.

## Add and trust a project

Choose **Add Project…** and select an `.xcodeproj` or `.xcworkspace`. AppShelf does not copy or edit the source project. Project details show the detected scheme, configuration, project team when available, and the source location. If the location has moved, choose **Locate Project…** and select the project again. A project with no eligible app scheme or multiple app targets needs to be corrected in Xcode.

Before the first build, open **Project Details…** and acknowledge the build-script warning. Xcode projects can run scripts on this Mac during a build. Review and trust the source before enabling builds.

AppShelf rechecks imported project settings when the library opens and every 60 minutes while the app is open. To check sooner, open **Project Details…** and choose **Check for Updates**. The check reads the selected scheme and configuration from disk; it does not build, install, or remove apps, change the source project or saved settings, or update AppShelf's installation record. If AppShelf cannot confirm the selected bundle identifier, installed status is **Unknown** and the result gives a next step. Correct the selected scheme/configuration or locate the project, then check again.

## Choose a device and run

Choose a paired iPhone in the sidebar and use its refresh control to update device and installed-app observations. AppShelf displays the latest observed connection and inventory time; stale inventory is labeled as last observed. An iPhone shown as paired but not connected can still be used: AppShelf contacts it before building and stops if it cannot be reached. Unlock the iPhone or connect it by cable if that happens. Select a managed project to see its status and actions. **Renew & Install** is the primary action; **Build & Install** is in the more-actions menu. **Open** launches the app from the last install AppShelf completed, after checking that it is still on the selected iPhone. Cancel remains available during an active build or install workflow; a stopped build does not proceed to installation. If installation completed before a later failure or cancellation, AppShelf records that installed artifact and its signing expiry while retaining the failed or cancelled operation result.

The **On this iPhone** sidebar list shows each unique app found in the selected phone's inventory, including apps represented by managed projects. Select a managed app to open its project details. Select an unmanaged app to see its bundle ID and choose **Open**. AppShelf checks the selected phone's current inventory again before launch; if the app is no longer installed, it stops. AppShelf cannot rebuild or renew an unmanaged app without its Xcode project. Project status derives only from the selected phone's inventory; another phone's inventory is never used.

## Expiry and installation records

The exact profile expiry is shown with a countdown. AppShelf checks the app and embedded app extensions and reports the earliest expiry. Missing signing information is shown as **Unknown**; dates at or before now are **Expired**. Expiry is read from the signed build artifact, not inferred from a device app name or bundle ID.

The installation details refer to the last install AppShelf completed, including its device, artifact digest, and observation time. AppShelf records it even if a later check or launch failed or was cancelled. A matching bundle ID or version does not prove that an app still has those exact bytes: an external same-ID replacement may not be detectable. Inventory is a separate observation of apps on the selected phone and does not change AppShelf's installation provenance.

## Free-account app limit

If Apple reports the free-account app limit during **Build & Install** or **Renew & Install**, AppShelf refreshes the phone used by that operation and offers **Review Installed Apps** when the query succeeds. Choose exactly one app from the refreshed list. Before removal, AppShelf shows a confirmation naming the app and warning that removal permanently deletes its local data. Cancel leaves installed apps unchanged.

After you confirm, AppShelf queries the same phone again immediately before removal. It removes only the selected app if that fresh query confirms the app is still present. AppShelf refreshes inventory afterward and automatically resumes the same pending Build & Install or Renew & Install once it verifies the app is absent. If removal or verification fails, the operation is cancelled, or the selected phone changes, AppShelf does not retry. If the retry reaches Apple's free-account limit again, AppShelf does not offer another cleanup. Other errors and cancellation do not offer cleanup, and AppShelf does not automatically remove another app.

## Local data and diagnostics

The versioned project library, bookmarks, project settings, device selection, per-device installed-app inventory, and last operation are stored in `~/Library/Application Support/AppShelf/library.json`. Per-project DerivedData is stored under `~/Library/Application Support/AppShelf/DerivedData/`; redacted failure diagnostics are under `~/Library/Application Support/AppShelf/Logs/`. AppShelf preserves an unreadable or unsupported library instead of replacing it. Failure alerts explain the next step; use **Show Details** to reveal the local diagnostic when one is available.

Failure logs include the operation type, UTC timestamp, stage, and error category. Device-related failures include the selected device name and identifier. When available, logs include a safe command summary, exit status, and redacted output. Command arguments are not logged, local project and build paths are redacted, and logs stay on this Mac.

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
