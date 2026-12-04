# Milestone Zero: Hardware Validation Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use `workflow-implementation` to execute this plan; it delegates implementation to a coding worker. Use `subagent-driven-development` for task-level execution. Steps use checkbox (`- [ ]`) syntax for tracking. Keep phone mutations on the explicitly selected sample app and record results before continuing.

**Goal:** Validate build, install, in-place replacement, signing expiry, paired Wi-Fi, and conditional app-data snapshot/restore on one disposable iPhone app.

**Architecture:** Create one minimal SwiftUI iOS sample app whose only data is a known file in its Documents directory. Use the installed Xcode command-line device tools for explicit, manual operations; keep generated builds outside the repository and record observed behavior rather than assuming support.

**Tech Stack:** SwiftUI, Xcode 26.6, `xcodebuild`, and the installed `xcrun devicectl`.

---

## Scope and fixed validation target

- Approved direction: native SwiftUI; this plan covers milestone zero only, not the AppShelf product UI or workflow.
- Baseline already observed read-only: macOS 26.5 (25F71), Xcode 26.6 (17F113), paired device **AppShelf test iPhone**, iPhone 15 Pro Max (`REDACTED_DEVICE_ID`). Reconfirm these at execution and record any change.
- Use only the disposable sample app and its generated data. Never use valuable app data or remove another app. Before each mutation, confirm the selected device name/identifier and sample bundle ID.
- `devicectl` is confirmed to support device listing, app listing, app install, and app-data copy. Use its documented JSON output for scripted listing; inspect the installed command help for exact syntax and supported copy domains before relying on them.
- If the installed tools cannot safely perform a requested stage, record it as blocked and stop that stage. Do not substitute private APIs, undocumented tools, or a broader device cleanup.
- No staging, commits, GitHub actions, or unrelated repository changes.

## Files and ownership

- Create `milestone-zero/HardwareSample.xcodeproj/` (Xcode project and shared `HardwareSample` scheme).
- Create `milestone-zero/HardwareSample/HardwareSampleApp.swift` and `milestone-zero/HardwareSample/ContentView.swift` (sample app entry and one-screen known-file controls).
- Create `milestone-zero/README.md` (purpose, build prerequisites, exact device/app safety boundary, and cleanup limited to this sample app).
- Create `milestone-zero/validation.md` (versions, chosen device and bundle ID, exact commands/tool help used, profile dates, transport, stage results, failures, and unresolved constraints; keep local identifiers in this local record).
- Keep DerivedData and exported snapshots under `/tmp/AppShelf-HardwareValidation/`; do not commit generated products or snapshots.
- Implementation owner: coding worker, GPT-6 Luna, medium reasoning. All device operations have one validation coordinator/operator because they share the same phone state. Final plan/result review: GPT-6.1 Sol, low reasoning. No parallel device work.

## Tasks

### Task 1: Create the disposable sample app

**Depends on:** None.

**Files:** The two Swift files, Xcode project/scheme, `milestone-zero/README.md`.

- [ ] Create a minimal iOS SwiftUI app named `HardwareSample`. Provide explicit Create test file and Read test file buttons for a stable sentinel in `Documents/appshelf-known-file.txt`; never create or overwrite it automatically on launch. Display absent/read/error states distinctly. Do not request network, location, contacts, photos, or other permissions.
- [ ] Set a locally unique bundle identifier under the selected Xcode Personal Team; record the final identifier. Do not store a team credential or signing secret in the project.
- [ ] Build for the explicitly selected iPhone using a temporary DerivedData path, for example:

  ```sh
  xcodebuild -project milestone-zero/HardwareSample.xcodeproj -scheme HardwareSample \
    -destination 'platform=iOS,id=REDACTED_DEVICE_ID' \
    -derivedDataPath /tmp/AppShelf-HardwareValidation/DerivedData build
  ```

**Gate:** Build succeeds for the selected device; the app writes and reads only its sentinel file. If signing needs an Xcode account/team selection, configure it in Xcode and record the resulting non-secret setting.

### Task 2: Validate USB install, launch, replacement, and actual expiry

**Depends on:** Task 1 gate.

**Files:** `milestone-zero/validation.md`.

- [ ] Reconfirm `sw_vers`, `xcodebuild -version`, and the paired device via `xcrun devicectl list devices`; use JSON output for any scripted parsing. Record the selected device identifier and sample bundle ID.
- [ ] Read the installed `devicectl` help for app listing, install, launch, remove, and copy-from/copy-to. Record the exact supported commands and app-data domain syntax before using them.
- [ ] Over USB, install and launch `HardwareSample`; create the sentinel and verify the displayed contents. Confirm the installed bundle identity through device app listing.
- [ ] Inspect the built `.app` profile and every embedded `.appex` profile. Decode each `embedded.mobileprovision` with `security cms -D -i`; record its UUID and `ExpirationDate`, including the earliest relevant extension expiry. Record “unknown” if a required profile/date is absent or unreadable.
- [ ] Rebuild/sign and install the same bundle ID in place, without uninstalling. Relaunch and verify the sentinel remains byte-for-byte unchanged. Re-read the new app and extension profile dates and report whether expiry actually advanced; do not infer a seven-day extension.

**Gate:** Device identity, successful launch, installed identity, sentinel preservation, and before/after profile expiry evidence are recorded. A failed build/install leaves the previous app untouched and the failure stage/log is recorded.

### Task 3: Repeat over the existing Wi-Fi pairing

**Depends on:** Task 2 gate and the device remaining paired on the existing network.

**Files:** `milestone-zero/validation.md`.

- [ ] Disconnect USB without changing pairing settings. Confirm the same named device is reachable through its existing Wi-Fi pairing; record how the tool reports transport.
- [ ] Repeat app listing, in-place install, launch, and sentinel read. Do not create a new pairing or enable a new network service for this experiment.

**Gate:** Record success or the exact point Wi-Fi pairing fails. A Wi-Fi failure does not authorize changing pairing/security settings; USB results remain separately recorded.

### Task 4: Validate conditional snapshot, removal, reinstall, restore, and interruption

**Depends on:** Task 2 gate; Task 3 may be recorded as failed without blocking USB-only snapshot checks.

**Files:** `milestone-zero/validation.md`.

- [ ] With the sample app installed and its sentinel verified, terminate the sample app through a supported command before copying; if a consistent snapshot cannot be established, stop before removal. Copy only its supported app-data domain to `/tmp/AppShelf-HardwareValidation/`. Record the command, captured domain, file hash, timestamp, and whether the result is complete. If the tool cannot export the domain reliably, stop before removal and record backup as unsupported.
- [ ] Exercise a failed or interrupted copy-from (disconnect USB during the copy if the command is active). Confirm the copy reports failure and do not issue a remove command; verify the sample app and sentinel remain on the phone.
- [ ] After a successful snapshot, reconfirm device and bundle ID, then explicitly remove **only** `HardwareSample`. Reinstall the same built app and verify through a supported container read that the sentinel is absent before restore, without launching it. If inspection requires a launch, record this limitation and do not claim restore-before-first-launch support.
- [ ] Restore only the captured domain to the same app identity on the same device using the documented copy-to operation. Disconnect during restore once; verify the snapshot still exists, reconnect through the already paired transport, retry restore, and verify the sentinel contents/hash in the app.
- [ ] If removal or restore syntax/domain support is missing, or restore would require an undocumented operation, stop at that gate. Do not test against another app or broaden the data copied.

**Gate:** Record each stage and failure boundary. Claim snapshot/restore support only if a successful same-device round trip restores the sentinel and the interrupted attempts preserve the app or completed snapshot as specified.

### Task 5: Review milestone evidence and close the validation record

**Depends on:** Tasks 1–4; skipped or blocked stages must be clearly marked with evidence.

**Files:** `milestone-zero/validation.md`, read-only review of all milestone-zero files.

- [ ] Have the review worker (GPT-6.1 Sol, low reasoning) check that every result is tied to the selected device/app, expiry is profile-derived, extension expiry is included, and no unsupported backup claim is made.
- [ ] Mark the milestone outcome as supported, partially supported, or blocked for each capability: USB, Wi-Fi, in-place file preservation, expiry renewal, snapshot, removal/reinstall/restore, and interruption recovery. Leave unsupported capabilities as explicit product decisions for a later approved milestone.

**Acceptance:** A concise local record contains the observed versions, exact selected device, exact tool commands, profile/extension dates, and pass/fail/block outcome for every gate. No unrelated app or data was changed.

## Dependency order

`Task 1 → Task 2 → Task 3 → Task 4 → Task 5`. All device-mutating tasks are sequential and owned by one operator. The final read-only review starts after the evidence is complete. No other implementation tasks are in scope.
