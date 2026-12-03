# Hardware validation record

## Task 1 — sample app build

- Host: macOS 26.5 (25F71), confirmed with `sw_vers`.
- Xcode: 26.6 (17F113), confirmed with `xcodebuild -version`.
- Selected device: AppShelf test iPhone, iPhone 15 Pro Max (`REDACTED_DEVICE_ID`), model iPhone16,2; `xcrun devicectl list devices` reported it connected.
- Bundle identifier: `com.appshelf.hardwarevalidation.sample`.
- Signing team: Personal Team configured in Xcode, team ID `REDACTED_TEAM_ID`; configured for automatic signing. No credentials or private keys were inspected.
- DerivedData: `/tmp/AppShelf-HardwareValidation/DerivedData`.

### Build results

- Passed unsigned generic iOS build:

  ```sh
  xcodebuild -project milestone-zero/HardwareSample.xcodeproj -scheme HardwareSample \
    -destination 'generic/platform=iOS' \
    -derivedDataPath /tmp/AppShelf-HardwareValidation/DerivedData \
    CODE_SIGNING_ALLOWED=NO build
  ```

- Selected-device signed build attempted with the plan's explicit device:

  ```sh
  xcodebuild -project milestone-zero/HardwareSample.xcodeproj -scheme HardwareSample \
    -destination 'platform=iOS,id=REDACTED_DEVICE_ID' \
    -derivedDataPath /tmp/AppShelf-HardwareValidation/DerivedData build
  ```

  This first attempt failed at signing (exit 65) because the project had no selected development team. After configuring the existing Personal Team, the retry below succeeded.

- Successful selected-device signed build using the existing Xcode authentication:

  ```sh
  xcodebuild -project milestone-zero/HardwareSample.xcodeproj -scheme HardwareSample \
    -destination 'platform=iOS,id=REDACTED_DEVICE_ID' \
    -derivedDataPath /tmp/AppShelf-HardwareValidation/DerivedData \
    -allowProvisioningUpdates build
  ```

  Result: **BUILD SUCCEEDED** (2026-12-03). The built app is signed for `com.appshelf.hardwarevalidation.sample`, TeamIdentifier `REDACTED_TEAM_ID`.
- Embedded profile decoded from `/tmp/AppShelf-HardwareValidation/DerivedData/Build/Products/Debug-iphoneos/HardwareSample.app/embedded.mobileprovision`: UUID `REDACTED_UUID`; created `2026-12-03T00:46:11+08:00`; expires `2026-12-10T00:46:11+08:00`. No `.appex` profiles were present.

### Sentinel behavior

- The stable path is `Documents/appshelf-known-file.txt`.
- App launch only reads the file. The explicit Create test file button uses a no-overwrite write; an existing file produces an error message. Read displays its contents. Missing-file, successful-read, and other read-error states have distinct messages.
- Local Foundation self-check passed: `swift /tmp/AppShelf-HardwareValidation/sentinel-check.swift` printed `PASS: existing sentinel rejected and original bytes preserved`.
- The app declares and requests no network, location, contacts, photos, or other permissions.

Tasks 2–5 have not been run. No install, launch, removal, or app-data mutation was performed on the phone for Task 1.

## Task 2 — USB install and launch attempt

- Recorded at `2026-12-02T16:55:43Z` (local clock: `2026-12-03T00:55:43+08:00`). Host reconfirmed: macOS 26.5 (25F71), Xcode 26.6 (17F113). Device listing reconfirmed physical iPhone 15 Pro Max (iPhone16,2), name `AppShelf test iPhone`, identifier `REDACTED_DEVICE_ID`, state `connected`, Developer Mode enabled. JSON recorded to `/tmp/AppShelf-HardwareValidation/devices-task2.json` and `/tmp/AppShelf-HardwareValidation/devices-before-install.json`.
- `devicectl` JSON reports `connectionProperties.transportType: localNetwork`, `pairingState: paired`, and `tunnelState: connected`. It did not report USB transport, so this install attempt is not evidence of a USB transport result.
- Exact bundle query before install: `xcrun devicectl device info apps --device REDACTED_DEVICE_ID --bundle-id com.appshelf.hardwarevalidation.sample --json-output /tmp/AppShelf-HardwareValidation/preinstall-app-task2.json`; succeeded with an empty `apps` array.
- Help inspected before device changes: `xcrun devicectl list devices --help`; `xcrun devicectl device info apps --help`; `xcrun devicectl device install app --help`; `xcrun devicectl device process launch --help`; `xcrun devicectl device uninstall app --help`; `xcrun devicectl device copy --help`; `xcrun devicectl help device copy from`; `xcrun devicectl help device copy to`. App listing accepts `--bundle-id`; install accepts a `.app` path; launch accepts a bundle identifier; uninstall accepts a bundle identifier. Copy domains listed are `temporary`, `appDataContainer`, `appGroupDataContainer`, and `systemCrashLogs`; app data uses the bundle ID as `--domain-identifier`. No copy or uninstall command was run.
- The app profile was re-decoded from the built app with `security cms -D -i /tmp/AppShelf-HardwareValidation/DerivedData/Build/Products/Debug-iphoneos/HardwareSample.app/embedded.mobileprovision`, then read from the decoded plist. UUID `REDACTED_UUID`; creation `2026-12-03T00:46:11+08:00`; expiration `2026-12-10T00:46:11+08:00` (UTC: `2026-12-02T16:46:11Z` and `2026-12-09T16:46:11Z`). A search of the built `.app` found no embedded `.appex` profiles.
- Install command: `xcrun devicectl device install app --device REDACTED_DEVICE_ID /tmp/AppShelf-HardwareValidation/DerivedData/Build/Products/Debug-iphoneos/HardwareSample.app --json-output /tmp/AppShelf-HardwareValidation/install-task2.json`. Failed before installation with CoreDeviceError 3002 / integrity verification failure. Device reported maximum installed apps using this free developer profile, listing `REDACTED_TEAM_ID.com.nearbutfar.phone`, `REDACTED_TEAM_ID.com.udyok.platform-proof`, and `REDACTED_TEAM_ID.com.prototype.BLETracker`. This app was not present in the preinstall query. No app was removed or otherwise changed. The JSON file exists and records `outcome: failed`, error code 3002 (`com.apple.dt.CoreDeviceError`), with the free-profile app-limit reason.
- **Stopped at install gate:** sample app was not verified installed and was not launched. No sentinel was created/read, no replacement or renewal attempted, and no app removal or app-data copying occurred. The signed app artifact is available at the path above, but profile renewal is untested.
- **User action needed:** resolve the Personal Team free-profile app limit through an authorized account/device configuration, then request continuation. Do not remove any listed app without the user's explicit direction. Also establish/confirm USB transport before claiming USB validation; this run used the existing `localNetwork` route reported by `devicectl`.

## Status update — 2026-12-03

- Coordinator reran the unsigned generic iOS build: **PASS**.
- Spec-compliance review of the Task 1 implementation: **PASS**.
- Task 1 build gate: **PASS** after the selected-team signed build succeeded. No device install or launch has been performed.

### Historical status before authorized device run (superseded)

The following status is retained as chronology only. Later entries below supersede these outcomes where noted; it is not the current capability summary:

- USB install and launch: blocked / not run.
- In-place file preservation after reinstall: subsequently passed over `localNetwork` transport; USB not tested.
- Built-artifact profile expiry: observed above (Dec 10, 2026 00:46:11 PST); the follow-up confirmed no expiry advancement after rebuild.
- Existing Wi-Fi pairing operations: blocked / not run at this point in the record.
- App-data snapshot and interrupted copy: blocked / not run.
- Removal, reinstall, restore, and interrupted restore: blocked / not run.

## Task 2 — authorized free-profile app slot and sample launch

- User explicitly authorized removing only `com.prototype.BLETracker` from the physical device `AppShelf test iPhone` to free one Personal Team app slot, with notice that uninstall deletes that app's local data. No backup was promised or attempted.
- Before mutation, `xcrun devicectl list devices --json-output /tmp/AppShelf-HardwareValidation/devices-authorized-removal.json` showed the connected device `AppShelf test iPhone`, identifier `REDACTED_DEVICE_ID`, iPhone 15 Pro Max (`iPhone16,2`). `xcrun devicectl device info details --device REDACTED_DEVICE_ID --json-output /tmp/AppShelf-HardwareValidation/device-authorized-removal.json` reconfirmed those values and physical reality. Transport reported `localNetwork` (tunnel protocol TCP), not USB.
- Exact bundle query before uninstall: `xcrun devicectl device info apps --device REDACTED_DEVICE_ID --bundle-id com.prototype.BLETracker --json-output /tmp/AppShelf-HardwareValidation/bletracker-preuninstall.json`; it returned only BLE Tracker, exact bundle ID `com.prototype.BLETracker`, version 1.0, build 1.
- Inspected `xcrun devicectl device uninstall app --help`, `xcrun devicectl device install app --help`, and `xcrun devicectl device process launch --help` before mutation. The uninstall accepts a bundle identifier, install accepts an app path, and launch accepts a bundle identifier.
- Exact authorized removal command: `xcrun devicectl device uninstall app --device REDACTED_DEVICE_ID com.prototype.BLETracker --json-output /tmp/AppShelf-HardwareValidation/bletracker-uninstall-authorized.json`. Result: `App uninstalled.` No other app was targeted.
- Installed the existing signed artifact without rebuilding: `xcrun devicectl device install app --device REDACTED_DEVICE_ID /tmp/AppShelf-HardwareValidation/DerivedData/Build/Products/Debug-iphoneos/HardwareSample.app --json-output /tmp/AppShelf-HardwareValidation/install-authorized-sample.json`. Result: `com.appshelf.hardwarevalidation.sample` installed at device URL `file:///private/var/containers/Bundle/Application/REDACTED_UUID/HardwareSample.app/`.
- Verified exact installed bundle with `xcrun devicectl device info apps --device REDACTED_DEVICE_ID --bundle-id com.appshelf.hardwarevalidation.sample --json-output /tmp/AppShelf-HardwareValidation/sample-installed-authorized.json`; result listed `HardwareSample`, bundle `com.appshelf.hardwarevalidation.sample`.
- Launched with `xcrun devicectl device process launch --device REDACTED_DEVICE_ID com.appshelf.hardwarevalidation.sample --json-output /tmp/AppShelf-HardwareValidation/sample-launch-authorized.json`; result: `Launched application with com.appshelf.hardwarevalidation.sample bundle identifier.`
- **Stopped after launch for the user to tap Create test file.** No sentinel was created or read by us. No renewal, rebuild, sample removal, backup, or other app action was performed. This run used the reported `localNetwork` route and is not USB validation.

## Task 2 — in-place rebuild and sentinel preservation follow-up

- Recorded at `2026-12-02T17:14Z` (local `2026-12-03T01:14+08:00`). Host remains macOS 26.5 (25F71), Xcode 26.6 (17F113). Reconfirmed the connected physical device `AppShelf test iPhone`, iPhone 15 Pro Max (`REDACTED_DEVICE_ID`), and exact installed bundle `com.appshelf.hardwarevalidation.sample`. Device transport continued to report `localNetwork` over TCP; this is not USB evidence.
- The installed `devicectl` help was read for `device process terminate`, `device info processes`, `device copy from`, `device install app`, and `device process launch`. Terminate requires a PID. The process listing showed PID `34103` executing from the HardwareSample app container; only that PID was terminated. The exact app data copy used the supported `appDataContainer` domain with identifier `com.appshelf.hardwarevalidation.sample` and source `Documents/appshelf-known-file.txt`.
- Pre-rebuild copy succeeded to `/tmp/AppShelf-HardwareValidation/preservation-before/appshelf-known-file.txt`. SHA-256: `2b01872fae3ae5fede28a78839ead04210478e52a0ddfbf6dbac7eea2dcf111c`.
- Rebuilt with the approved selected-device command:

  ```sh
  xcodebuild -project milestone-zero/HardwareSample.xcodeproj -scheme HardwareSample \
    -destination platform=iOS,id=REDACTED_DEVICE_ID \
    -derivedDataPath /tmp/AppShelf-HardwareValidation/DerivedData \
    -allowProvisioningUpdates build
  ```

  Result: **BUILD SUCCEEDED**. The same bundle installed in place with `xcrun devicectl device install app --device REDACTED_DEVICE_ID /tmp/AppShelf-HardwareValidation/DerivedData/Build/Products/Debug-iphoneos/HardwareSample.app`; no uninstall was performed. The following app listing reported `HardwareSample` / `com.appshelf.hardwarevalidation.sample`, then `devicectl` launched that bundle successfully.
- Re-decoded the rebuilt app's `embedded.mobileprovision` with `security cms -D -i`. Profile UUID remains `REDACTED_UUID`; creation remains `2026-12-02T16:46:11Z`, expiry remains `2026-12-09T16:46:11Z`. No expiry advancement occurred. No `.appex` directories were present. SHA-256 of the rebuilt executable and profile are respectively `40475630de09f267a4d0bfd55536ca4938db4426adc06bc92467496edee1907b` and `5b538b63a000355ee6084b612021b73194aae12905f32de96c4a3fb51957da33`; the pre-rebuild hashes were the same values.
- Post-install launch and app-data-container copy succeeded to `/tmp/AppShelf-HardwareValidation/preservation-after/appshelf-known-file.txt`. Its SHA-256 matches the pre-rebuild copy exactly, and `cmp` reported `BYTE_COMPARE=PASS`.
- **Preservation result: PASS for in-place install/rebuild on the currently reported `localNetwork` transport.** Profile renewal: **not observed**. USB validation remains untested. Stopped at the requested preservation gate; no snapshot-domain backup, app removal, restore, or interruption test was attempted. Evidence JSON, profile plists, and the two sentinel copies remain in `/tmp/AppShelf-HardwareValidation/`.

## Task 4 — conditional snapshot gate (2026-12-03)

- Reconfirmed the selected physical device and exact app before operations: `AppShelf test iPhone`, iPhone 15 Pro Max (`REDACTED_DEVICE_ID`); installed app `com.appshelf.hardwarevalidation.sample`. Device listing and details are in `/tmp/AppShelf-HardwareValidation/task4-devices.json` and `task4-device.json`; exact app listing is in `task4-app.json`.
- Although the user confirmed the USB cable is physically connected, `devicectl` reports `transportType: localNetwork`, `tunnelTransportProtocol: tcp`, `pairingState: paired`, and `tunnelState: connected`. This run is recorded as local-network/TCP transport; it does not establish USB transport.
- The sample process filter returned no running HardwareSample process (`task4-processes.json`), so there was no process to terminate. No other process was targeted.
- Re-read the installed `device copy from` and `device copy to` help. Supported domain types include `appDataContainer`; its identifier is the app bundle ID. Help documents copying a file or directory and the `--source` argument, but does not describe a special whole-container export operation.
- Tried copying the domain root with `--source .` to fresh directory `/tmp/AppShelf-HardwareValidation/task4-snapshot-20261203T0125Z/` using domain `appDataContainer` / `com.appshelf.hardwarevalidation.sample`. The command failed with CoreDeviceError 7000; the device error included `NSFilePath = /private/var/mobile/Containers/Data/Application/REDACTED_UUID/.` and “File paths cannot contain '..'.” Evidence: `task4-snapshot-copy.json` (plus command output). The tool therefore did not provide a reliable complete app-container export through this root-copy attempt.
- The supported path-level copy of `Documents/appshelf-known-file.txt` succeeded to the snapshot directory. Its size is 38 bytes and SHA-256 is `2b01872fae3ae5fede28a78839ead04210478e52a0ddfbf6dbac7eea2dcf111c`, matching the previously recorded sentinel. A second copy to the `verify/` subdirectory produced the same hash. Evidence: `task4-sentinel-copy.json`, `task4-sentinel-verify.json`, and both files under `/tmp/AppShelf-HardwareValidation/task4-snapshot-20261203T0125Z/`.
- Exercised a non-destructive failed copy-from using nonexistent source `Documents/appshelf-intentionally-missing-for-task4.txt`. It returned `outcome: failed`, CoreDeviceError 7000 (“Failed to retrieve the file node”); JSON: `task4-failed-copy.json`. This tests a missing-source failure only; it is not evidence about disconnects or interrupted transfers. No remove command was issued.
- After the failed copy, the exact app listing still showed `HardwareSample` / `com.appshelf.hardwarevalidation.sample` (`task4-app-after-failed-copy.json`), and a new sentinel copy succeeded with the expected hash above. No app was removed, reinstalled, or launched during Task 4.
- **Stopped at the safe snapshot gate:** only the sentinel file was copied successfully; no complete container manifest or completeness guarantee was established. This is an incomplete partial artifact, not a completed backup. As required, no sample removal, reinstall, or restore was attempted. Interruption recovery remains untested; the authorized real-disconnect exercise was not simulated. The partial copies and JSON evidence are retained under `/tmp/AppShelf-HardwareValidation/`; no prior artifacts were deleted.
- Capability result: app-data file copy for a known path is supported; complete app-container snapshot via root source `.` is blocked by the observed tool failure. Removal/reinstall/restore and interruption recovery remain untested and unsupported by this run. Existing app data and all non-sample apps were left unchanged.

### Task 4 continuation — valid root path and completed round trip

- Clarification: the earlier `--source .` failure was a path spelling problem; it did **not** establish that container-root export is unsupported. Installed help for `device info files` documents `--subdirectory` as defaulting to the domain root. A read-only root listing (`xcrun devicectl device info files --device REDACTED_DEVICE_ID --domain-type appDataContainer --domain-identifier com.appshelf.hardwarevalidation.sample --json-output /tmp/AppShelf-HardwareValidation/task4-container-list.json`) reported 22 entries. Retrying copy-from with `--source /` succeeded (`task4-root-copy-slash.json`).
- The app was not running. The root listing before and after the copy was identical. Comparison found all 22 listed paths present in the snapshot (14 directories, 8 files), no missing or extra entries, no symlinks, and matching sizes. The resulting container tree occupied 11,696 KiB. SHA-256 manifest is `/tmp/AppShelf-HardwareValidation/task4-snapshot-20261203T0125Z/task4-snapshot-SHA256SUMS.txt`; complete snapshot is `/tmp/AppShelf-HardwareValidation/task4-snapshot-20261203T0125Z/container-root/`. The sentinel hash in the captured container is `2b01872fae3ae5fede28a78839ead04210478e52a0ddfbf6dbac7eea2dcf111c`. Device listing evidence after copy: `task4-container-list-after-copy.json`.
- Before removal, the exact selected device and app were reconfirmed in `task4-device-before-remove.json`, `task4-devices-before-remove.json`, and `task4-app-before-remove.json`. Removed only `com.appshelf.hardwarevalidation.sample` with `xcrun devicectl device uninstall app --device REDACTED_DEVICE_ID com.appshelf.hardwarevalidation.sample --json-output /tmp/AppShelf-HardwareValidation/task4-sample-uninstall.json`. Reinstalled the same existing signed artifact at `/tmp/AppShelf-HardwareValidation/DerivedData/Build/Products/Debug-iphoneos/HardwareSample.app` with `xcrun devicectl device install app --device REDACTED_DEVICE_ID /tmp/AppShelf-HardwareValidation/DerivedData/Build/Products/Debug-iphoneos/HardwareSample.app --json-output /tmp/AppShelf-HardwareValidation/task4-sample-reinstall.json`. The installed bundle listing is `task4-app-reinstalled.json`.
- Before launching the reinstalled app, a supported copy-from of `Documents/appshelf-known-file.txt` failed with CoreDeviceError 7000, confirming the sentinel was absent in the fresh container. Evidence: `task4-postinstall-sentinel-check.json`. No launch occurred before this check.
- Restored only the captured appDataContainer contents to the same bundle ID and device with `xcrun devicectl device copy to --device REDACTED_DEVICE_ID --domain-type appDataContainer --domain-identifier com.appshelf.hardwarevalidation.sample --source /tmp/AppShelf-HardwareValidation/task4-snapshot-20261203T0125Z/container-root --destination / --json-output /tmp/AppShelf-HardwareValidation/task4-restore.json`; result succeeded. Post-restore device listing again contained 22 paths with the same path set as the snapshot listing (`task4-container-after-restore.json`). Copying out the sentinel succeeded with SHA-256 `2b01872fae3ae5fede28a78839ead04210478e52a0ddfbf6dbac7eea2dcf111c` (`task4-restored-sentinel.json`). The app was then launched (`task4-launch-after-restore.json`); a further copy-from still had the same hash (`task4-restored-sentinel-after-launch.json`).
- **Round-trip result: PASS** for a same-device, same-bundle appDataContainer snapshot, removal, reinstall, and restore. The initial missing-source test remains only a failed-copy check, not an interrupted transfer. No physical disconnect or interrupted restore was performed; recovery from disconnection remains untested. Transport during this run continued to report `localNetwork`/TCP despite the physically connected cable.

## Current capability summary — 2026-12-03

Task 4's ordinary same-device snapshot/remove/reinstall/restore round trip passed and was independently reviewed for specification compliance. The broader Task 4 gate remains incomplete because interrupted copy-from and interrupted restore/disconnect recovery were not exercised. The USB cable was physically connected per user confirmation, but `devicectl` continued to report `localNetwork` over TCP; USB transport is therefore unknown. No isolated USB-disconnect Wi-Fi experiment was performed. The observed paired `localNetwork` operations passed for install/launch, in-place preservation, and snapshot/restore, but do not establish behavior on an independently isolated Wi-Fi route.

Connectivity context: the Mac is using the iPhone Personal Hotspot for internet. Connectivity is to remain unchanged; no Wi-Fi toggle or other network change was requested. The attached cable plus `localNetwork`/TCP reporting still does not prove USB-only transport.

| Capability | Current outcome | Evidence and limit |
| --- | --- | --- |
| USB install/launch | **Unknown / not validated** | Cable physically present, but tool reported `localNetwork`/TCP. No USB transport result. |
| Paired Wi-Fi operations | **Partial** | Existing pairing on the reported `localNetwork` route supported install/launch, preservation, and snapshot/restore. No USB-disconnect experiment isolated Wi-Fi. |
| In-place file preservation | **Supported for tested case** | Sentinel bytes/hash matched before and after same-bundle in-place rebuild/install and launch over the reported `localNetwork` route. |
| Signing expiry renewal | **Partial / not observed** | Profile UUID unchanged; expiry remained 2026-12-09T16:46:11Z across rebuild. This run did not extend expiry. No extension profiles were present. |
| App-data snapshot | **Partial** | Root copy succeeded; 22 listed paths matched with matching sizes and no missing/extra paths or symlinks. Hash manifest retained. This demonstrates the tested sample container, not a general app-data guarantee. |
| Removal, reinstall, and restore | **Supported for tested case** | Same-device, same-bundle round trip passed; sentinel absent after reinstall before restore and matched after restore and launch. |
| Interrupted copy/restore recovery | **Blocked / untested** | Missing-source failure was tested, but no active transfer was interrupted and no physical disconnect/recovery was attempted. |

Snapshot contents, SHA-256 manifest, sentinel copies, and JSON command/device evidence remain under `/tmp/AppShelf-HardwareValidation/`, including `task4-snapshot-20261203T0125Z/`. Earlier artifacts were retained. These results do not guarantee preservation of keychain, cloud-backed, shared-container, or other data outside the captured `appDataContainer` tree. Remaining hardware work is to establish/report actual USB transport, run a controlled existing-pairing Wi-Fi-only check after USB disconnect, and validate interrupted copy-from and restore recovery before claiming those capabilities. No full app-data guarantee is established.

Reviews recorded so far: specification compliance for Task 1; quality review for Tasks 1–2; and specification review of Task 4's ordinary snapshot/remove/reinstall/restore evidence, which passed with the limitations above. The Task 4 gate and milestone-wide final review are not complete; no final quality review is claimed.
