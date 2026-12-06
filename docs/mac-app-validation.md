# AppShelf Mac app validation

Status: the local app build and all 69 macOS tests pass; project setup and persistence were observed in the AppShelf UI. HardwareSample Build & Install and Renew & Install both completed and opened the app. The signing expiry remained Dec 10, 2026 at 00:46, and the known sentinel hash matched before and after both in-place operations. The row shows the expiry after a fresh app observation, then returns to Unknown after the 120-second observation window until refreshed. A separate test-project install failed at Apple’s free-account limit; no app was removed or retried. USB-only behavior remains unproven.

2026-12-06 behavior amendment: after the user confirms removal, AppShelf now resumes the same pending Build & Install or Renew & Install once only after a fresh query verifies the selected app is absent. Failed/cancelled/unverified removals and device changes do not start the retry; a retry that hits the free-account limit again does not offer another cleanup. This code/documentation amendment was not built, tested, or exercised on hardware in this turn.

## Existing baseline evidence

This is prior `HardwareSample` evidence from [`milestone-zero/validation.md`](../milestone-zero/validation.md), not a result from the new AppShelf Mac app:

- Recorded host: macOS 26.5 (25F71); Xcode 26.6 (17F113).
- Approved hardware target: paired iPhone 15 Pro Max **AppShelf test iPhone**, UDID `REDACTED_DEVICE_ID`.
- Sample project: `milestone-zero/HardwareSample.xcodeproj`, scheme `HardwareSample`, bundle ID `com.appshelf.hardwarevalidation.sample`.
- The existing record reports a successful signed sample build, install/launch, in-place file preservation, and a same-device snapshot/remove/reinstall/restore round trip. It reports the observed CoreDevice route as `localNetwork`/TCP, not proven USB-only transport.
- The recorded profile expiry remained `2026-12-09T16:46:11Z` across rebuild; expiry advancement was not observed. No extension profile was present in that artifact.
- The record's capability summary gives USB as unknown, renewal as partial/no advancement observed, and interrupted copy/restore recovery as untested. Consult the dated entries in the baseline for chronology and limits.

Reconfirm the current host, Xcode, phone identity/state, sample state, and available free-account slot before any new hardware operation. Baseline records do not establish current state.

## New AppShelf Mac app checks

Record only observed results below. The prior HardwareSample baseline is separate evidence and does not establish current device state.

### Issue #2 — imported project update checks (2026-12-05)

This feature was validated with synthetic project and inspector fixtures only.
No iPhone inventory, installation, removal, or other hardware operation was
performed.

```sh
xcodebuild -project AppShelf.xcodeproj -scheme AppShelf \
  -destination 'platform=macOS' \
  -derivedDataPath /tmp/AppShelf-MacApp/DerivedData build

xcodebuild -project AppShelf.xcodeproj -scheme AppShelf \
  -destination 'platform=macOS' \
  -derivedDataPath /tmp/AppShelf-MacApp/DerivedData test
```

Results:

- Build succeeded.
- Tests succeeded: **120 passed, 0 failed, 0 skipped**.
- Full result bundle: `/tmp/AppShelf-MacApp/DerivedData/Logs/Test/Test-AppShelf-2026.12.05_09-20-00-+0800.xcresult`.
- Focused `ProjectUpdateCheckTests` coverage passed with 8 tests, including changed identity, missing/ambiguous/empty identity, unreadable bookmarks, stale request ordering, selection invalidation, batch cancellation, and diagnostic redaction.
- Review gates passed: specification compliance and code quality. No hardware validation is claimed for the hourly scheduler or update-check UI.
- Final integrated review passed with no actionable findings.

### Failure-log context — 2026-12-06

Validation used deterministic fixtures and the macOS test destination. No
iPhone inventory, install, launch, removal, or other device operation was
performed for this change.

Executed from the repository root:

```sh
xcodebuild -project AppShelf.xcodeproj -scheme AppShelf \
  -destination 'platform=macOS' \
  -derivedDataPath /tmp/AppShelf-MacApp/DerivedData build

xcodebuild -project AppShelf.xcodeproj -scheme AppShelf \
  -destination 'platform=macOS' \
  -derivedDataPath /tmp/AppShelf-MacApp/DerivedData test
```

Results:

- Build succeeded.
- Full test suite succeeded: **169 passed, 0 failed, 0 skipped** on macOS 26.5 (arm64).
- Result bundle: `/tmp/AppShelf-MacApp/DerivedData/Logs/Test/Test-AppShelf-2026.12.06_02-19-07-+0800.xcresult`.
- Specification-compliance and code-quality reviews passed, followed by a final integrated review with no actionable findings.
- Fixtures cover contextual redaction for project, source, build-product, and temporary paths; retained failure details after project relocation; unavailable process metadata; and failure logging boundaries. No hardware validation is claimed for these behaviors.

### Final integrated validation — automatic retry, request-bound diagnostics, and stale-recovery invalidation — 2026-12-06

Executed from the repository root on arm64 macOS 26.5 after integrating the
automatic-retry UI, request-bound diagnostic, and stale-recovery invalidation
fixes. No device operations or manual UI validation were performed.

```sh
xcodebuild -project AppShelf.xcodeproj -scheme AppShelf \
  -destination 'platform=macOS' \
  -derivedDataPath /tmp/AppShelf-MacApp/DerivedData build

xcodebuild -project AppShelf.xcodeproj -scheme AppShelf \
  -destination 'platform=macOS' \
  -derivedDataPath /tmp/AppShelf-MacApp/DerivedData test
```

Results:

- Build succeeded.
- Full test suite succeeded: **171 passed, 0 failed, 0 skipped** on arm64 macOS 26.5.
- Result bundle: `/tmp/AppShelf-MacApp/DerivedData/Logs/Test/Test-AppShelf-2026.12.06_11-53-56-+0800.xcresult`.
- Final specification-compliance and code-quality review: **PASS**.
- Fixtures now cover superseded recovery invalidation and operation matching. These
  results provide no device or manual UI evidence for the automatic-retry behavior.

### Local build, test, and launch

Observed from the repository root on 2026-12-03:

```sh
xcodebuild -project AppShelf.xcodeproj -scheme AppShelf \
  -destination 'platform=macOS' \
  -derivedDataPath /tmp/AppShelf-MacApp/FinalReviewDerivedData test

xcodebuild -project AppShelf.xcodeproj -scheme AppShelf \
  -destination 'platform=macOS' \
  -derivedDataPath /tmp/AppShelf-MacApp/FinalReviewDerivedData build

open /tmp/AppShelf-MacApp/FinalReviewDerivedData/Build/Products/Debug/AppShelf.app
```

Results:

- `xcodebuild -project AppShelf.xcodeproj -scheme AppShelf -destination 'platform=macOS' -derivedDataPath /tmp/AppShelf-MacApp/FinalReviewDerivedData test` — succeeded: **69 passed, 0 failed, 0 skipped**. Full result bundle: `/tmp/AppShelf-MacApp/FinalReviewDerivedData/Logs/Test/Test-AppShelf-2026.12.04_01-59-41-+0800.xcresult`.
- Standalone `xcodebuild` build with the same project, scheme, destination, and DerivedData path — succeeded.
- The rebuilt AppShelf app was visibly open in the Mac UI.

### UI persistence and project setup — Partial

Using the visible AppShelf Mac app:

1. Add only `milestone-zero/HardwareSample.xcodeproj` through the native project picker.
2. Choose `HardwareSample`; explicitly select **AppShelf test iPhone** after confirming its UDID and current connection state.
3. Acknowledge the app's trusted-project/build-script notice. Imported project build scripts may execute.
4. Confirm the selected scheme, configuration/team where shown, and device are displayed accurately.
5. Quit and reopen AppShelf. Confirm the project, settings, and device selection persist; verify unavailable/moved projects offer Locate without deleting source files.

Observed in the visible AppShelf UI:

- The Add Project picker selected `~/Projects/AppShelf/milestone-zero/HardwareSample.xcodeproj`; Open was enabled and the project was imported.
- The `HardwareSample` scheme, Debug configuration, and Team ID `REDACTED_TEAM_ID` were shown. Explicit project trust was set.
- After restarting AppShelf, the project, device selection, and trust state were still present.
- At the initial check, the device dropdown had `AppShelf test iPhone` selected, but AppShelf and a fresh `xcrun devicectl list devices --json-output` both reported it unavailable/disconnected. USB enumeration via `system_profiler SPUSBDataType -detailLevel mini | rg -i 'iphone|apple mobile|product name'` returned no match.
- On a later recheck, the user confirmed the phone was already connected. Fresh `xcrun devicectl list devices` reported the approved UDID `REDACTED_DEVICE_ID` connected with `pairingState=paired`, `tunnelState=connected`, `transportType=wired`, and `tunnelTransportProtocol=tcp`. AppShelf Refresh visibly reported `AppShelf test iPhone` connected and “Transport reported by Xcode: wired.”
- After the user replied `ready`, a fresh device list again showed the approved identifier connected. `devicectl device info lockState` reported `unlockedSinceBoot=true`, and an exact bundle-ID query found `HardwareSample` / `com.appshelf.hardwarevalidation.sample` already installed. AppShelf was restarted from the newly built app; its project, scheme, and selected device remained present. Refresh visibly reported connected at 23:14 and Xcode's route as `wired`.
- The user has confirmed the USB cable is connected. The Mac USB tree (`system_profiler SPUSBDataType -detailLevel mini`) still returned no iPhone match, while `devicectl` reported `transportType=wired` and a TCP tunnel. USB-only behavior is not established; no hotspot or network settings were changed.

Project setup and persistence were observed. The later recheck reconfirmed the approved phone identity and connected state.

### Build, install, launch, renewal, and provenance — Completed for HardwareSample

Before each device-mutating action, reconfirm the exact device (name and UDID), connection state, sample bundle ID, and safe slot state in the UI and with read-only device inspection where needed. Operate only on `HardwareSample` and the approved phone.

1. From the AppShelf UI, run **Build & Install**. The user screenshot showed success and “App installed and opened. Signing expiry: 12/10/2026, 00:46.”
2. Read-only `devicectl` inspection confirmed the approved iPhone remained connected/unlocked and `com.appshelf.hardwarevalidation.sample` was installed. AppShelf persisted the matching device ID, bundle ID, artifact digest, and profile expiry.
3. A read-only copy of `Documents/appshelf-known-file.txt` before and after Build & Install returned identical 38-byte files with SHA-256 `2b01872fae3ae5fede28a78839ead04210478e52a0ddfbf6dbac7eea2dcf111c` (`BYTE_COMPARE=PASS`).
4. After refreshing the selected device, the user ran **Renew & Install** on the top HardwareSample row. AppShelf reported “App installed and opened. Signing expiry is unchanged: 12/10/2026, 00:46.” The persisted operation completed at `2026-12-03T18:10:06Z`; the install record has the same embedded expiry `2026-12-09T16:46:11Z` and artifact digest `0593606b4b6a7197a46d1afeb7ec7e3ac337049f7d01402271163f6605f91330`.
5. A read-only copy of the same sentinel before and after renewal again returned identical 38-byte files with SHA-256 `2b01872fae3ae5fede28a78839ead04210478e52a0ddfbf6dbac7eea2dcf111c` (`BYTE_COMPARE=PASS`). A final targeted `devicectl` query confirmed the approved HardwareSample bundle remained installed.

Do not remove another app or free a slot. If install is blocked by the free-account app limit, stop and record the error without cleanup. Keep iPhone Personal Hotspot and network settings unchanged. Report transport exactly as the tools report it; a connected cable is not proof of USB transport.

At the initial offline attempt, clicking **Build & Install** displayed: “The selected iPhone is disconnected or unavailable. Reconnect and refresh the device list.” After reconnect, CUA clicks returned `Computer Use server error -10005: noWindowsAvailable`; the user performed the authorized actions in the open AppShelf window. Screenshots showed both Build & Install and Renew & Install succeeding on HardwareSample.

The final persisted HardwareSample installation record contains device ID `REDACTED_DEVICE_ID`, bundle ID `com.appshelf.hardwarevalidation.sample`, artifact SHA-256 `0593606b4b6a7197a46d1afeb7ec7e3ac337049f7d01402271163f6605f91330`, install time `2026-12-03T18:10:06Z`, and embedded-profile expiry `2026-12-09T16:46:11Z`. `security cms` read the same expiry from the built artifact, and no `.appex` extension was present. The displayed expiry matched the signed artifact record and did not advance after renewal.

Before installation, `devicectl device copy from` retrieved `Documents/appshelf-known-file.txt` to `/tmp/AppShelf-HardwareValidation/app-shelf-build-20261203/before-build.txt`. After the user-reported operation, the same path was copied to `/tmp/AppShelf-HardwareValidation/app-shelf-build-20261204/after-build.txt`. Both files were 38 bytes with SHA-256 `2b01872fae3ae5fede28a78839ead04210478e52a0ddfbf6dbac7eea2dcf111c`; `cmp` reported `BYTE_COMPARE=PASS`. A targeted `devicectl device info apps` query confirmed `HardwareSample` / `com.appshelf.hardwarevalidation.sample` remained installed on the approved device.

A separate AppShelf operation failed at 00:06 local time. Apple reported the free-account limit. No app was removed or retried during that operation. This did not prevent the subsequent in-place HardwareSample renewal. After reopening AppShelf at 02:02, a fresh installed-app observation let HardwareSample display “5 days left” and “Expires Dec 10, 2026 at 00:46.” Once that observation exceeded 120 seconds, the row returned to Unknown until refreshed. USB isolation was not attempted.

Xcode reported the transport as `wired`; `tunnelTransportProtocol=tcp`. The user confirmed the cable was connected, but `system_profiler` did not list an iPhone. This does not prove USB-only isolation, and no isolation experiment was performed. Hotspot/network settings were untouched. USB-only proof remains deferred.

### Safe failure and state checks — Partial

Use deterministic fixtures/injected command results for cancellation, build failure, unavailable/locked device, missing or moved project, and free-slot errors. Do not disconnect or re-pair the phone or alter networking to simulate errors. Verify a failed or cancelled build never reaches install/launch, and no failure path uninstalls an app. Record focused behavior-test results for countdown/unknown/expired boundaries, extension minimum expiry, restart/wake recovery, and argument handling. Check keyboard access and readable busy/error states in the UI.

The earlier unavailable-device UI path gave the reconnect/refresh instruction above. The full macOS suite passed: 69 passed, 0 failed, 0 skipped. The user screenshots confirm HardwareSample build/install, Open, and Renew & Install completed. The pre/post sentinel comparisons passed for both in-place operations. A fresh app-list observation displayed the expiry after restart; the row transitions back to Unknown when that observation is more than 120 seconds old. Keyboard `Down` selected the HardwareSample row, and the accessibility tree exposed the project action labels. The free-account-limit error was readable and deterministic error/cancellation fixtures passed; full keyboard activation and busy-progress UI were not exercised.

## Hardware and GUI prerequisites

- A Mac with the approved Xcode installation and the AppShelf project built locally.
- The paired approved iPhone available and explicitly identifiable as AppShelf test iPhone / `REDACTED_DEVICE_ID`; Developer Mode/pairing and connection state must be checked at time of use.
- Existing Xcode authentication and a safe Personal Team app slot. Do not inspect or collect credentials. Stop at an account-limit failure.
- Keep the current hotspot/network configuration intact. USB isolation is deferred; no unplug/re-pair/network experiment is part of this checklist.
- Visible Mac UI control was used to inspect and operate AppShelf for the observations recorded above.
- Record observed facts only. If an operation is blocked or a capability cannot be measured safely, mark it blocked/unknown with the reason rather than inferring support.

## Installed-app inventory and error alerts — 2026-12-05

Executed from the repository root:

```sh
xcodebuild -project AppShelf.xcodeproj -scheme AppShelf -destination 'platform=macOS' -derivedDataPath /tmp/AppShelf-MacApp/DerivedData build
xcodebuild -project AppShelf.xcodeproj -scheme AppShelf -destination 'platform=macOS' -derivedDataPath /tmp/AppShelf-MacApp/DerivedData test
```

Results:

- Build succeeded.
- Full test suite succeeded: **112 passed, 0 failed, 0 skipped**. Result bundle: `/tmp/AppShelf-MacApp/DerivedData/Logs/Test/Test-AppShelf-2026.12.05_06-34-36-+0800.xcresult`.
- The earlier synthetic fixtures cover per-device inventory persistence and migration, current/stale/unknown status and 120-second aging, selected project bundle identity, inventory parsing, friendly failures and diagnostic redaction, and the one-app recovery gates including confirmation, re-query, exact removal, verification, cancellation, and a separately invoked retry. Those historical checks predate the 2026-12-06 automatic-retry amendment and do not validate it.
- No manual GUI or UI automation was performed for this check. The user separately authorized a read-only phone inventory refresh for the AppShelf launch. Automated validation remained fixture-based; no install or removal test was performed.
