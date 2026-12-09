# Mac QA: sidebar row selection and project-add feedback

**Status:** Draft procedure; run only against the final integrated candidate.

**Scope:** Visible macOS QA for approved issue [#8](https://github.com/hornley/AppShelf/issues/8). This document verifies the project sidebar row, selected-project appearance, and add-project feedback. It does not authorize any phone operation.

## Safety boundary

- Do not select a device, refresh installed-app inventory, open an app, build/install/renew an app, remove an app, or change network/hotspot settings.
- App startup may perform read-only paired-device discovery. The verifier must use a fresh temporary `CFFIXED_USER_HOME`; confirm no device is selected before proceeding. The marked QA sample inventory is permitted while the actual selected device remains nil. Do not visit or interact with a device picker if startup selected one unexpectedly; quit and report the isolation failure.
- The **On this iPhone** rows in this procedure come only from a Debug launch fixture. They do not represent a device, are not persisted, and must not trigger device services. Refresh is disabled and the accessible note must say that this is QA sample inventory with no device selected.
- Use only temporary project fixtures created by this run. The project picker can grant access to the fixture; acknowledge a build-script trust prompt only if shown, but do not build or run the project.
- Preserve existing `.agents/` QA files, the user's saved library/device selection, HardwareSample, discovery files, and all evidence.

## Candidate and evidence

Run from the repository root. Record the candidate commit and fingerprint of the executable in the exact built app bundle. Pass `SWIFT_ACTIVE_COMPILATION_CONDITIONS=DEBUG` to include the QA-only fixture code; this project does not define `DEBUG` in its Debug configuration by default. This build's bundle identifier is shared with the installed AppShelf, so launching its executable directly can forward activation to the installed app. The procedure therefore launches a byte-identical executable from a copied bundle with a unique bundle identifier and display name. Keep that temporary clone under `~/Applications` so CUA enumerates it; bind only the matching unique bundle ID returned by `cua.listApps()`. The current local candidate is ad-hoc link-signed and has no sealed resources or `Info.plist` binding; make the identity edits only in the clone. If the final candidate differs and cannot be cloned and launched with these checks, stop and report the isolation failure. Do not launch the original built bundle, use AppShelf by its common name or original bundle identifier, or use an older app already open in the Dock.

Run all interdependent shell blocks in one persistent zsh session from setup through cleanup. Later blocks call functions and reuse variables defined earlier; do not start a fresh shell between blocks. Launch Services may own the app process, so the zsh session does not need to own it.

```sh
set -euo pipefail
git rev-parse HEAD
xcodebuild -project AppShelf.xcodeproj -scheme AppShelf -configuration Debug \
  -destination 'platform=macOS' \
  -derivedDataPath /tmp/AppShelf-MacApp/DerivedData \
  SWIFT_ACTIVE_COMPILATION_CONDITIONS=DEBUG build
APP_BUNDLE=/tmp/AppShelf-MacApp/DerivedData/Build/Products/Debug/AppShelf.app
APP_EXECUTABLE="$APP_BUNDLE/Contents/MacOS/AppShelf"
test -d "$APP_BUNDLE"
test -x "$APP_EXECUTABLE"
file "$APP_EXECUTABLE"
shasum -a 256 "$APP_EXECUTABLE"
ORIGINAL_BUNDLE_ID=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$APP_BUNDLE/Contents/Info.plist")
printf 'original_bundle_id=%s\n' "$ORIGINAL_BUNDLE_ID"
```

Create a unique QA home, fixtures, and evidence directory under `/tmp`; record their paths in the evidence transcript. Keep evidence outside the temporary home so cleanup does not erase it.

```sh
set -euo pipefail
QA_ROOT="$(mktemp -d /tmp/appshelf-issue8-qa.XXXXXX)"
QA_HOME="$QA_ROOT/home"
FIXTURES="$QA_ROOT/fixtures"
EVIDENCE="$QA_ROOT/evidence"
QA_SUFFIX="$(basename "$QA_ROOT" | tr -cd '[:alnum:]')"
QA_BUNDLE_ID="com.appshelf.qa.issue8.$QA_SUFFIX"
QA_DISPLAY_NAME="AppShelf QA $QA_SUFFIX"
APP_CLONE="$HOME/Applications/AppShelf-QA-$QA_SUFFIX.app"
CLONE_EXECUTABLE="$APP_CLONE/Contents/MacOS/AppShelf"
CLONE_EXECUTABLE="$(python3 -c 'import os,sys; print(os.path.realpath(sys.argv[1]))' "$CLONE_EXECUTABLE")"
mkdir -p "$QA_HOME" "$FIXTURES" "$EVIDENCE" "$HOME/Applications"
test ! -e "$APP_CLONE"
cp -R milestone-zero/HardwareSample.xcodeproj "$FIXTURES/QA Sample.xcodeproj"
cp -R milestone-zero/HardwareSample.xcodeproj "$FIXTURES/QA Alternate.xcodeproj"
sed -i '' 's|container:HardwareSample.xcodeproj|container:QA Sample.xcodeproj|g' \
  "$FIXTURES/QA Sample.xcodeproj/xcshareddata/xcschemes/HardwareSample.xcscheme"
sed -i '' 's|container:HardwareSample.xcodeproj|container:QA Alternate.xcodeproj|g' \
  "$FIXTURES/QA Alternate.xcodeproj/xcshareddata/xcschemes/HardwareSample.xcscheme"
mkdir -p "$FIXTURES/Invalid QA Project.xcodeproj"
printf 'not a valid Xcode project\n' > "$FIXTURES/Invalid QA Project.xcodeproj/project.pbxproj"
for fixture in "$FIXTURES/QA Sample.xcodeproj" "$FIXTURES/QA Alternate.xcodeproj"; do
  xcodebuild -list -json -project "$fixture"
  settings="$(xcodebuild -showBuildSettings -json -project "$fixture" -scheme HardwareSample)"
  printf '%s\n' "$settings"
  FIXTURE_PATH="$fixture" FIXTURE_SETTINGS="$settings" python3 -c 'import json,os,sys; p=os.environ["FIXTURE_PATH"]; data=json.loads(os.environ["FIXTURE_SETTINGS"]); rows=data if isinstance(data,list) else data.get("buildSettings",[]); eligible=[r for r in rows if r.get("buildSettings",{}).get("PRODUCT_TYPE")=="com.apple.product-type.application" and "iphoneos" in r.get("buildSettings",{}).get("SUPPORTED_PLATFORMS","").split()]; assert eligible, f"No iOS application target eligible for iphoneos in {p}"; print(f"fixture={p} eligible_iOS_application_targets={len(eligible)}")'
done
ditto "$APP_BUNDLE" "$APP_CLONE"
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $QA_BUNDLE_ID" "$APP_CLONE/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleDisplayName $QA_DISPLAY_NAME" "$APP_CLONE/Contents/Info.plist" 2>/dev/null || \
  /usr/libexec/PlistBuddy -c "Add :CFBundleDisplayName string $QA_DISPLAY_NAME" "$APP_CLONE/Contents/Info.plist"
/usr/libexec/PlistBuddy -c 'Add :LSEnvironment dict' "$APP_CLONE/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Add :LSEnvironment:CFFIXED_USER_HOME string $QA_HOME" "$APP_CLONE/Contents/Info.plist"
/usr/libexec/PlistBuddy -c 'Add :LSEnvironment:APPSHELF_QA_INSTALLED_APPS string 1' "$APP_CLONE/Contents/Info.plist"
/usr/libexec/PlistBuddy -c 'Add :LSEnvironment:APPSHELF_QA_PROJECT_ADD_DELAY string 1' "$APP_CLONE/Contents/Info.plist"
test -x "$CLONE_EXECUTABLE"
ORIGINAL_SHA="$(shasum -a 256 "$APP_EXECUTABLE" | awk '{print $1}')"
CLONE_SHA="$(shasum -a 256 "$CLONE_EXECUTABLE" | awk '{print $1}')"
test "$ORIGINAL_SHA" = "$CLONE_SHA"
test "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$APP_CLONE/Contents/Info.plist")" = "$QA_BUNDLE_ID"
test "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleDisplayName' "$APP_CLONE/Contents/Info.plist")" = "$QA_DISPLAY_NAME"
CLONE_LS_ENV=$(/usr/libexec/PlistBuddy -c 'Print :LSEnvironment:CFFIXED_USER_HOME' "$APP_CLONE/Contents/Info.plist")
test "$CLONE_LS_ENV" = "$QA_HOME"
test "$(/usr/libexec/PlistBuddy -c 'Print :LSEnvironment:APPSHELF_QA_INSTALLED_APPS' "$APP_CLONE/Contents/Info.plist")" = "1"
test "$(/usr/libexec/PlistBuddy -c 'Print :LSEnvironment:APPSHELF_QA_PROJECT_ADD_DELAY' "$APP_CLONE/Contents/Info.plist")" = "1"
plutil -extract LSEnvironment json -expect dictionary -o /dev/null "$APP_CLONE/Contents/Info.plist"
test "$QA_HOME" != "$HOME"
test ! -e "$QA_HOME/Library/Application Support/AppShelf"
printf 'clone_bundle=%s\nclone_executable=%s\nclone_bundle_id=%s\nclone_display_name=%s\nclone_executable_sha256=%s\nclone_ls_environment_type=dictionary\nclone_ls_environment_CFFIXED_USER_HOME=%s\n' \
  "$APP_CLONE" "$CLONE_EXECUTABLE" "$QA_BUNDLE_ID" "$QA_DISPLAY_NAME" "$CLONE_SHA" "$CLONE_LS_ENV"
```

Save terminal output, including the candidate SHA, executable SHA-256, command outcomes, timestamps, and final observations, in `$EVIDENCE/transcript.txt`. Save numbered screenshots in the same directory. Avoid screenshots containing unrelated personal data. Record failed or skipped checks explicitly; do not turn missing evidence into a pass.

## Build, launch, and isolation/readiness checks

1. Confirm the build command exited successfully and the bundle/executable checks above succeeded. Record the full `git rev-parse HEAD`, original bundle path, original bundle ID, original executable path, `file` result, and SHA-256. Record the clone bundle/executable paths, unique bundle ID/display name, matching clone executable SHA-256, and the clone's `LSEnvironment:CFFIXED_USER_HOME` value. The original built bundle and executable must remain unchanged. If `ditto`, either plist update, either environment verification, fingerprint equality, or identity verification fails, stop before launch and report the isolation failure. The `LSEnvironment` edit applies only to the temporary clone and is removed with it during cleanup.
2. Launch only the uniquely identified copied app bundle through Launch Services. Its unique bundle ID prevents activation from forwarding to the installed AppShelf, and its `Info.plist` supplies the fresh home through `LSEnvironment:CFFIXED_USER_HOME`. Do not use a PID reported by `open`. Resolve the process by enumerating AppShelf-named processes and matching each process's `lsof -d txt` executable path exactly to the canonical `$CLONE_EXECUTABLE`. Require exactly one match; if no match or more than one match exists, stop without relaunch. `lsof` excludes the installed app because its executable path differs. Confirm `cua.listApps()` contains exactly one entry with `$QA_BUNDLE_ID` and `$QA_DISPLAY_NAME`; bind `cua.getApp()` using that inventoried ID. Do not bind by the `/tmp` source bundle path, common name AppShelf, or `$ORIGINAL_BUNDLE_ID`.

   ```sh
   set -euo pipefail
   /usr/bin/open -n "$APP_CLONE"

   find_clone_pid() {
     local pid matches=()
     while IFS= read -r pid; do
       [ -n "$pid" ] || continue
       if lsof -a -p "$pid" -d txt -Fn 2>/dev/null | sed -n 's/^n//p' | grep -Fx "$CLONE_EXECUTABLE" >/dev/null; then
         matches+=("$pid")
       fi
     done < <(pgrep -x AppShelf || true)
     if [ "${#matches[@]}" -gt 1 ]; then
       printf 'process_discovery_failure=expected_one_clone_match found=%s\n' "${#matches[@]}" >&2
       return 2
     fi
     if [ "${#matches[@]}" -eq 0 ]; then
       return 1
     fi
     printf '%s\n' "${matches[1]}"
   }

   assert_clone_process() {
     local discovered_pid
     discovered_pid="$(find_clone_pid)" || return 1
     if [ "$discovered_pid" != "$APP_PID" ] || ! kill -0 "$APP_PID" 2>/dev/null; then
       printf 'process_identity_failure=expected_pid:%s discovered_pid:%s\n' "$APP_PID" "$discovered_pid" >&2
       return 1
     fi
     printf 'process_identity=pid:%s executable:%s\n' "$APP_PID" "$CLONE_EXECUTABLE"
   }

   deadline=$(( $(date +%s) + 30 ))
   while :; do
     if match_count="$(find_clone_pid 2>/dev/null)"; then
       APP_PID="$match_count"
       break
     else
       discovery_status=$?
       if [ "$discovery_status" -eq 2 ]; then
         printf 'process_discovery_failure=multiple_clone_matches\n' >&2
         exit 1
       fi
     fi
     if [ "$(date +%s)" -ge "$deadline" ]; then
       printf 'process_discovery_failure=timeout_after_30_seconds\n' >&2
       exit 1
     fi
     sleep 1
   done
   assert_clone_process
   printf 'launch_bundle=%s\nlaunch_pid=%s\nlaunch_executable=%s\n' \
     "$APP_CLONE" "$APP_PID" "$CLONE_EXECUTABLE"
   ```

3. Wait at most 30 seconds for readiness before any UI input. On every pass, require the recorded PID to remain alive and `lsof` to report the canonical exact clone executable path recorded during setup as its text executable. This confirms that `APP_PID` still names the app launched through Launch Services. Stop immediately on process exit or identity mismatch; stop on timeout without relaunching. The fresh isolated home and AppShelf state path were confirmed absent before launch, so a still-absent `library.json` does not by itself fail readiness: startup awaits read-only paired-device discovery before persisting selection, and discovery may take longer than this bounded wait. If `library.json` appears during the wait, validate it before binding CUA. If it remains absent, bind CUA read-only to the exact `$APP_CLONE` bundle path or unique `$QA_DISPLAY_NAME`, confirm the visible window identifies as that clone, and observe the Projects list, no selected device, and marked QA sample inventory without input. Proceed only if the clone identity is unambiguous, Projects is empty, and no device is selected. Stop if any project or actual selection is visible, identity is ambiguous, or the visible state cannot be confirmed. Never refresh inventory, select or open a device/app, or relaunch after failure. Use the following readiness check:

   ```sh
   set -euo pipefail
   LIBRARY_STATE="$QA_HOME/Library/Application Support/AppShelf"
   LIBRARY_FILE="$LIBRARY_STATE/library.json"
   deadline=$(( $(date +%s) + 30 ))
   LIBRARY_FILE_SEEN=0
   while :; do
     if ! assert_clone_process; then
       printf 'readiness_failure=clone_process_missing_ambiguous_or_changed\n'
       exit 1
     fi
     if [ -e "$LIBRARY_FILE" ]; then
       LIBRARY_FILE_SEEN=1
       break
     fi
     if [ "$(date +%s)" -ge "$deadline" ]; then
       printf 'readiness_result=library_snapshot_absent_after_30_seconds path=%s\n' "$LIBRARY_FILE"
       break
     fi
     sleep 1
   done
   assert_clone_process
   ps -p "$APP_PID" -o pid=,stat=,command=
   lsof -a -p "$APP_PID" -d txt
   test "$QA_HOME" != "$HOME"
   test "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$APP_CLONE/Contents/Info.plist")" = "$QA_BUNDLE_ID"
   test "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleDisplayName' "$APP_CLONE/Contents/Info.plist")" = "$QA_DISPLAY_NAME"
   test "$(/usr/libexec/PlistBuddy -c 'Print :LSEnvironment:CFFIXED_USER_HOME' "$APP_CLONE/Contents/Info.plist")" = "$QA_HOME"
   if [ "$LIBRARY_FILE_SEEN" -eq 1 ]; then
     python3 -c 'import json,sys; s=json.load(open(sys.argv[1])); assert s["projects"] == []; assert s.get("selectedDevice") is None; print("readiness_source=persisted_snapshot projects=0 selectedDevice=null")' "$LIBRARY_FILE"
   else
     printf 'readiness_source=read_only_UI_observation library_file_absent=%s\n' "$LIBRARY_FILE"
   fi
   ```

   The same clone process must remain alive, `lsof` must list the canonical `$CLONE_EXECUTABLE` path exactly, and the clone `CFFIXED_USER_HOME`, unique bundle/display identity, and both QA environment flags must still match setup. When a snapshot exists, it must be readable, have an empty `projects` array, and have a null or absent `selectedDevice`; an existing unreadable, malformed, non-empty, or selected snapshot is a failure. The two sample apps are view-only fixtures and do not change this requirement. When the snapshot remains absent, only the read-only clone-bound CUA observation described above can establish readiness. Do not bind by the common name AppShelf or `$ORIGINAL_BUNDLE_ID`. If the visible identity or CUA binding cannot be confirmed safely, stop and record failure; do not interact with the installed AppShelf. After read-only CUA binding and observation, run `assert_clone_process` again; proceed only if the same PID and exact clone executable remain uniquely matched. Do not relaunch if process discovery fails.

4. The setup checks asserted that `$QA_HOME` differs from the normal user home and that `$QA_HOME/Library/Application Support/AppShelf` did not exist before launch. Before any UI input, reconfirm the clone environment, both QA flags (`APPSHELF_QA_INSTALLED_APPS=1` and `APPSHELF_QA_PROJECT_ADD_DELAY=1`), and a clean state either from a valid empty snapshot or, if `library.json` is still absent, from the read-only visible clone UI showing an empty Projects list and no selected device. Immediately before the first UI input, run `assert_clone_process` again and stop if the exact PID/executable is no longer the sole clone match. Then check whether `library.json` appeared; if so, validate that it is readable, has an empty `projects` array, and has a null or absent `selectedDevice`. Stop if it is unreadable, malformed, contains any project, or has a selected device. Stop if the state path is under the normal user home, `$QA_HOME` equals `$HOME`, either flag or any clone identity/process/environment check fails, any project or device selection is visible, or the visible state is ambiguous. The user's normal home/library must not be used or altered. Read-only startup device discovery is allowed; no device selection or inventory refresh is allowed.
5. In the UI, verify no device is selected, **On this iPhone** displays the QA sample inventory note and both named rows, and Refresh is disabled. Confirm the QA note is accessible. Capture `01-isolated-empty-state.png`. Do not select a device or trigger Refresh.

## Temporary project fixtures

The copied projects are prepared and validated before AppShelf launches. Each temporary shared scheme's `ReferencedContainer` points to its renamed `.xcodeproj` container; the original `HardwareSample` files are untouched. `xcodebuild -list -json` and `-showBuildSettings -json` are read-only fixture checks. Confirm the scheme exposes at least one iOS application target whose `SUPPORTED_PLATFORMS` contains `iphoneos` before opening either fixture in the app. This matches AppShelf's scheme eligibility check; `SDKROOT` can be an absolute SDK path. Never run `xcodebuild build` on either fixture. The two copied projects supply real project containers for selection and duplicate checks; AppShelf derives each display name from its `.xcodeproj` directory name, so they appear as `QA Sample` and `QA Alternate`. The malformed project directory exercises inspection failure. If a copy or validation fails, stop and record the issue; do not substitute HardwareSample in place.

## Visible UI procedure

Use screenshots at the points indicated. Prefer the app's visible UI and standard keyboard navigation. Do not use automation that invokes hidden app actions or interacts with a phone.

1. **Add success and progress.** Click **Add Project…**, choose `$FIXTURES/QA Sample.xcodeproj`, and confirm the picker. The clone-only delay flag holds the Debug add flow for about two seconds after `.adding` begins and before project inspection. Capture the visible progress indicator and disabled Add control during this window, then wait for completion. Expected: a visible success result naming `QA Sample` beside the add control. Capture `01-add-success.png` separately.
2. **Project-row selection and styling.** Add `$FIXTURES/QA Alternate.xcodeproj` through **Add Project…** and confirm its `QA Alternate` row and details appear. Click the `QA Alternate` row label and verify its details. Then click the `QA Sample` row's trailing blank area at the far right. Expected: selection changes to `QA Sample`, its details appear, and its row shows selection styling. Verify the accent fill spans the row, with a slim leading accent rail and stronger project label, and remains visible while details are shown. Capture `02-project-row-selected.png`.
3. **Installed-app-row selection.** Click **QA Notes Sample** by its label, then click far-right whitespace on the **QA Weather Sample** row. Expected: selection changes to QA Weather Sample, its unmanaged-app detail appears, and the row selection fill follows it. Capture `03-installed-row-selected.png`. This uses only the in-memory QA fixture while `selectedDeviceID` and persisted `selectedDevice` remain nil. Verify Refresh and the app-open action are disabled; do not invoke either.
4. **Duplicate project.** Click **Add Project…** again and select the same `QA Sample` fixture path. Expected: an explicit already-in-Projects result, with no duplicate row. Confirm there remains exactly one `QA Sample` entry and the `QA Alternate` row remains. Capture `04-already-present.png`.
5. **Picker cancellation.** Start another add, then cancel/close the native picker without selecting a location. Expected: the last add result remains unchanged; no new success or failure appears. Capture `05-picker-cancel.png`.
6. **Inspection failure and details.** Click **Add Project…** and select `$FIXTURES/Invalid QA Project.xcodeproj`. Expected: a concise failure beside the add control, no new project row, and **Show Details** when a diagnostic path is available. Click **Show Details**. Confirm it opens the diagnostic record/file viewer, then return to AppShelf. Capture `06-add-failure.png` and `07-failure-details.png`. Do not edit the fixture or trust/build it to force a different error.
7. **Keyboard and accessibility.** Using keyboard focus/navigation, reach the add control, a project row, an installed-app row, add status, and failure details action. Confirm visible focus and that VoiceOver announces useful names/statuses (or record an accessibility limitation). Confirm the sample inventory note is announced. Do not use VoiceOver actions that enter the device picker or trigger inventory refresh. Record observations in the transcript.

Expected outcomes follow the approved issue spec. A behavior that cannot be observed or a control that is unavailable must be recorded as blocked/failed, with the reason; do not infer success from source code or unit tests.

## Cleanup and closeout

1. Remove only the temporary `QA Sample` and `QA Alternate` library entries created during this run, using the app UI while it is available. This changes the isolated `$QA_HOME` only. Do not remove any user's normal library entry or source project.
2. Quit only the AppShelf process started by this procedure. Use the app's Quit command if possible; otherwise send `TERM` only to the recorded `$APP_PID`, then confirm it exited with `ps`. Do not terminate other AppShelf instances.
3. Remove only the copied candidate bundle at the exact `$APP_CLONE` path in `~/Applications`, both valid project fixture copies, the malformed fixture, and temporary home created under `$QA_ROOT`, after confirming the clone process has exited. Preserve `$EVIDENCE` and its screenshots/transcript/log; remove only `$APP_CLONE`, `$FIXTURES`, and `$QA_HOME`. Never delete another app from `~/Applications`, `$QA_ROOT`, or `$EVIDENCE`.
4. The evidence record must state candidate HEAD; original bundle path, ID, and executable fingerprint; clone bundle path, unique ID/display name, matching executable fingerprint, and `LSEnvironment:CFFIXED_USER_HOME` value; exact build command/result; Launch Services bundle path, uniquely discovered PID, and process/readiness checks before and after CUA binding and immediately before first input; isolated-home path and empty/absent library state path check before input; how the clean state was proven (valid persisted snapshot with empty projects and null/absent `selectedDevice`, or absent pre-launch state plus read-only clone UI observation showing empty Projects and no selected device); each numbered result; whether progress was captured; project count before/after duplicate; failure details result; cleanup performed; and the explicit blocked/unknown phone-row result.

The **On this iPhone** row selection criterion is exercised only through the Debug in-memory sample rows while no device is selected. Do not select a device, refresh inventory, open an app, or perform any phone operation.
