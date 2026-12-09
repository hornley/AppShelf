# Mac QA: device observation display and app icon

## Candidate and target

Run from the repository root on macOS with Xcode selected. Use the current PR head and the macOS target. AppShelf's paired-device discovery and installed-app inventory refresh are read-only. Do not install, remove, or launch an iPhone app, or change pairing or network settings.

Create separate temporary directories for the cloned app, its fresh home, and retained evidence. Record the source commit before building:

Run every shell block in one persistent zsh session because later blocks reuse these variables and functions.

```sh
QA_ROOT="$(mktemp -d /tmp/appshelf-device-observation-qa.XXXXXX)"
QA_HOME="$QA_ROOT/home"
EVIDENCE="$(mktemp -d /tmp/appshelf-device-observation-evidence.XXXXXX)"
QA_SUFFIX="$(basename "$QA_ROOT" | tr -cd '[:alnum:]')"
QA_BUNDLE_ID="com.appshelf.qa.devicestatus.$QA_SUFFIX"
QA_DISPLAY_NAME="AppShelf QA $QA_SUFFIX"
APP_CLONE="$HOME/Applications/AppShelf-QA-$QA_SUFFIX.app"
CLONE_EXECUTABLE="$APP_CLONE/Contents/MacOS/AppShelf"
CLONE_EXECUTABLE="$(python3 -c 'import os,sys; print(os.path.realpath(sys.argv[1]))' "$CLONE_EXECUTABLE")"
mkdir -p "$QA_HOME" "$EVIDENCE" "$HOME/Applications"
git rev-parse HEAD | tee "$EVIDENCE/source-commit.txt"
xcodebuild -project AppShelf.xcodeproj -scheme AppShelf \
  -destination 'platform=macOS' \
  -derivedDataPath /tmp/AppShelf-MacApp/DerivedData build
```

Identify the built artifact and record its bundle identifier and executable hash:

```sh
APP=/tmp/AppShelf-MacApp/DerivedData/Build/Products/Debug/AppShelf.app
/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$APP/Contents/Info.plist" | tee "$EVIDENCE/bundle-id.txt"
shasum -a 256 "$APP/Contents/MacOS/AppShelf" | tee "$EVIDENCE/executable-sha256.txt"
ORIGINAL_SHA="$(shasum -a 256 "$APP/Contents/MacOS/AppShelf" | awk '{print $1}')"
ORIGINAL_BUNDLE_ID="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$APP/Contents/Info.plist")"
test ! -e "$APP_CLONE"
ditto "$APP" "$APP_CLONE"
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $QA_BUNDLE_ID" "$APP_CLONE/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleDisplayName $QA_DISPLAY_NAME" "$APP_CLONE/Contents/Info.plist" 2>/dev/null || \
  /usr/libexec/PlistBuddy -c "Add :CFBundleDisplayName string $QA_DISPLAY_NAME" "$APP_CLONE/Contents/Info.plist"
/usr/libexec/PlistBuddy -c 'Add :LSEnvironment dict' "$APP_CLONE/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Add :LSEnvironment:CFFIXED_USER_HOME string $QA_HOME" "$APP_CLONE/Contents/Info.plist"
test "$(shasum -a 256 "$APP_CLONE/Contents/MacOS/AppShelf" | awk '{print $1}')" = "$ORIGINAL_SHA"
test "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$APP_CLONE/Contents/Info.plist")" = "$QA_BUNDLE_ID"
test "$(/usr/libexec/PlistBuddy -c 'Print :LSEnvironment:CFFIXED_USER_HOME' "$APP_CLONE/Contents/Info.plist")" = "$QA_HOME"
shasum -a 256 "$APP/Contents/Resources/AppIcon.icns" "$APP_CLONE/Contents/Resources/AppIcon.icns" | tee "$EVIDENCE/icon-sha256.txt"
cmp "$APP/Contents/Resources/AppIcon.icns" "$APP_CLONE/Contents/Resources/AppIcon.icns"
test "$QA_HOME" != "$HOME"
test ! -e "$QA_HOME/Library/Application Support/AppShelf"
printf 'clone_bundle=%s\nclone_executable=%s\nclone_bundle_id=%s\nclone_display_name=%s\nclone_user_home=%s\n' \
  "$APP_CLONE" "$CLONE_EXECUTABLE" "$QA_BUNDLE_ID" "$QA_DISPLAY_NAME" "$QA_HOME" | tee "$EVIDENCE/clone-identity.txt"
```

The original bundle identifier should be `com.appshelf.AppShelf`. The clone's executable must hash-match the built artifact; only the clone's bundle identifier, display name, and Launch Services user-home environment are changed. Keep the clone under `~/Applications` so it appears in the app inventory. Launch only this uniquely named clone with `open -n "$APP_CLONE"`. Do not launch or bind to the original bundle or an already-running installed AppShelf.

Resolve the running process by matching its executable path to the canonical clone path. Require exactly one match before opening or clicking the app. Confirm the computer-use app inventory contains exactly one entry with `$QA_BUNDLE_ID` and `$QA_DISPLAY_NAME`, then bind to that inventoried bundle ID. Do not use the PID printed by `open` or bind by the common app name.

```sh
find_clone_pids() {
  local pid
  while IFS= read -r pid; do
    [ -n "$pid" ] || continue
    if lsof -a -p "$pid" -d txt -Fn 2>/dev/null | sed -n 's/^n//p' | grep -Fx "$CLONE_EXECUTABLE" >/dev/null; then
      printf '%s\n' "$pid"
    fi
  done < <(pgrep -x AppShelf || true)
}

open -n "$APP_CLONE"
APP_PIDS=""
for attempt in $(seq 1 30); do
  APP_PIDS="$(find_clone_pids)"
  MATCH_COUNT="$(printf '%s\n' "$APP_PIDS" | sed '/^$/d' | wc -l | tr -d ' ')"
  if [ "$MATCH_COUNT" = 1 ]; then
    break
  fi
  if [ "$MATCH_COUNT" -gt 1 ]; then
    printf 'process_discovery_failure=multiple_clone_matches\n' >&2
    exit 1
  fi
  sleep 1
done
test "${MATCH_COUNT:-0}" = 1
printf '%s\n' "$APP_PIDS" | tee "$EVIDENCE/clone-pid.txt"
```

After startup, inspect the isolated library without printing device identifiers. Run this check before selecting a device, then run it again after selection and refresh with the exact displayed device name:

```sh
LIBRARY_PATH="$QA_HOME/Library/Application Support/AppShelf/library.json"
check_qa_library() {
  QA_LIBRARY="$LIBRARY_PATH" QA_EXPECTED_DEVICE_NAME="$1" python3 - <<'PY'
import json
import os

with open(os.environ["QA_LIBRARY"], encoding="utf-8") as source:
    library = json.load(source)
projects = library.get("projects", [])
selected = library.get("selectedDevice")
inventories = library.get("installedAppsByDeviceID", {})
expected_name = os.environ["QA_EXPECTED_DEVICE_NAME"]
assert not projects, f"QA library contains {len(projects)} projects"
if expected_name == "none":
    assert selected is None, "A device was selected before the QA path"
    assert not inventories, "Inventory data exists before device selection"
else:
    assert selected and selected.get("name") == expected_name, "Selected device does not match this QA run"
    assert set(inventories).issubset({selected["id"]}), "Inventory data belongs to another device"
print(f"projects=0 selected_device={'absent' if selected is None else 'qa-only'} inventory_devices={len(inventories)} identifiers=redacted")
PY
}

check_qa_library none
```

Before interacting, confirm the computer-use app inventory has exactly one entry matching `$QA_BUNDLE_ID` and `$QA_DISPLAY_NAME`, its process executable path is exactly `CLONE_EXECUTABLE`, and the isolated-home checks above passed. Bind to that inventoried bundle ID. Record the source commit, original and clone bundle IDs, executable hash equality, process path, unique bundle ID, macOS target, and app readiness. Repeat the source-commit, original/clone executable hash, process-path, and bundle-ID checks afterward; all must still match.

Before launch, verify `$QA_HOME/Library/Application Support/AppShelf` does not exist. After startup, AppShelf's load/persist cycle should create a library with no projects and no selected device. After selecting the approved device, verify the library still has no projects, the selected-device record matches the name observed in this QA run, and any installed-app inventory data is keyed only to that selected device. Do not copy data from the real AppShelf library. Record counts/presence only; keep device identifiers out of evidence.

## User paths

1. In the QA clone window, locate the paired iPhone picker above **On this iPhone**. Read `xcrun devicectl list devices` and confirm the displayed target is the approved paired iPhone from `AGENTS.md`. Record the connection state Xcode naturally reports—connected, disconnected, or unavailable—and only claim the state actually observed. Keep its identifier out of the evidence file. Do not reconnect, re-pair, lock, unlock, install, remove, or launch anything on the phone. The clone's fresh home must contain only QA data; do not copy or modify the real AppShelf library.
2. Select the approved phone in the picker and click the circular refresh icon. This performs paired-device discovery and refreshes the installed-app observation in the QA clone's isolated home. Confirm the selected-device row shows, from left to right, the iPhone symbol/style for the state actually reported, the device's actual name, and a cable/network symbol matching the transport reported by Xcode. `usb` and `wired` map to a cable symbol; `network` and `localNetwork` map to Wi-Fi. An unrecognized transport has no transport symbol. Record only the connection state and transport actually observed; unavailable or missing data must not be described as connected or disconnected.
3. Set `SELECTED_DEVICE_NAME` to the exact name shown in the picker, then run `check_qa_library "$SELECTED_DEVICE_NAME"`. Confirm the line below the row shows the observation date and a 24-hour `HH:mm` time matching the Mac's local refresh minute. If refresh completes within the same minute as the prior observation, an unchanged display is expected and is not a failure. Do not compare against a hard-coded device name or timestamp.
4. Confirm the refresh control has no text label, presents the `arrow.clockwise` symbol, and exposes the accessible/help name **Refresh paired devices**. Compare its compact icon treatment with the refresh control beside **On this iPhone**. If VoiceOver is available, inspect the refresh control and status symbols without activating any other action.
5. Inspect the running app's Dock/Finder icon and compare it with the approved shelf-and-iPhone design. Confirm that it is crisp at normal macOS icon sizes. The source asset is `AppShelf/Assets.xcassets/AppIcon.appiconset`; its catalog declares the standard macOS sizes from 16 through 1024 pixels. Record which visible surface was checked.

## Disconnected-state limit

The disconnected iPhone symbol is selected when paired-device discovery reports a disconnected observation. Do not unplug the phone, change pairing/network state, or manufacture a stale state in the user's library to force this path. If a paired device is already naturally reported disconnected, record the observed name, disconnected symbol, secondary styling, and timestamp. Otherwise record this visual state as unverified; the live run must not be described as covering it.

## Evidence and cleanup

Save screenshots and a short transcript in `$EVIDENCE`, including the candidate identity, target, clone process path and bundle ID, displayed device name, connection state, reported transport, visible date/time, refresh accessibility/help label, icon surface, and any limitation. Sanitize device identifiers and personal data. The only expected state changes are QA data under `$QA_HOME` from selecting and refreshing the device. After the run, quit only the process whose executable path matches `$CLONE_EXECUTABLE`, remove only `$APP_CLONE` and `$QA_ROOT`, and preserve `$EVIDENCE`. Do not remove or alter the user's saved projects, library, pairing, network, or installed apps.
