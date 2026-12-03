# HardwareSample

A disposable SwiftUI app for validating Xcode build and signing behavior on one explicitly selected iPhone. Its only app data is `Documents/appshelf-known-file.txt`, created only after the user taps **Create test file**. Launch reads the sentinel to show whether it is absent, readable, or in an error state; creating an existing sentinel reports an error and preserves its contents.

## Build

Requires Xcode with an iOS SDK. The project uses the shared `HardwareSample` scheme and bundle identifier `com.appshelf.hardwarevalidation.sample`. For local hardware work, select the intended device explicitly and keep generated files outside this repository:

```sh
export APPSHELF_DEVICE_ID="your-paired-iPhone-identifier"
xcodebuild -project milestone-zero/HardwareSample.xcodeproj -scheme HardwareSample \
  -destination "platform=iOS,id=${APPSHELF_DEVICE_ID}" \
  -derivedDataPath /tmp/AppShelf-HardwareValidation/DerivedData build
```

Signing uses Xcode automatic signing. Select your Personal Team in Xcode; the project stores no Team ID, account credential, or signing secret.

## Device safety boundary

Operate only on the disposable `HardwareSample` app and a paired iPhone explicitly selected for the test. Before any device mutation, reconfirm the current device identity and this sample bundle ID. Do not use this app to inspect or remove other apps or data. The app requests no network, location, contacts, photo, or other permissions.

Cleanup, if needed, is limited to removing `com.appshelf.hardwarevalidation.sample` from that explicitly selected device and deleting its own generated local build/snapshot files under `/tmp/AppShelf-HardwareValidation/`. Never remove another app or broaden cleanup to device data.
