---
name: verify-appshelf
description: Verify AppShelf's macOS SwiftUI interface and read-only paired iPhone inventory using an isolated app clone; use when validating user-visible behavior.
---

# Verify AppShelf

Draft until the integrated candidate has been built and this procedure has been run end to end. Read `AGENTS.md` and the relevant [feature map](features/README.md). The primary surface is the macOS SwiftUI app. Device discovery and inventory are read-only; do not build, install, launch, or remove any phone app, change network or pairing, or use a real library. Use only the approved paired iPhone if its identity can be confirmed; otherwise report the phone paths blocked. Never collect device identifiers or unrelated app names in evidence.

## Launch

From the repository root, run these blocks in one persistent zsh session. The parent build must already have produced the integrated candidate. Failures stop the run; use cleanup below for any resources created. Do not launch the original app or another AppShelf instance.

```sh
set -euo pipefail
APP=/tmp/AppShelf-MacApp/IntegratedData/Build/Products/Debug/AppShelf.app
QA_ROOT="$(mktemp -d /tmp/appshelf-verify.XXXXXX)"
QA_HOME="$QA_ROOT/home"
FIXTURES="$QA_ROOT/fixtures"
EVIDENCE="$(mktemp -d /tmp/appshelf-verify-evidence.XXXXXX)"
QA_SUFFIX="$(basename "$QA_ROOT" | tr -cd '[:alnum:]')"
QA_BUNDLE_ID="com.appshelf.qa.verify.$QA_SUFFIX"
QA_DISPLAY_NAME="AppShelf QA $QA_SUFFIX"
APP_CLONE="$HOME/Applications/AppShelf-QA-$QA_SUFFIX.app"
CLONE_EXECUTABLE="$(python3 -c 'import os,sys; print(os.path.realpath(sys.argv[1]))' "$APP_CLONE/Contents/MacOS/AppShelf")"
mkdir -p "$QA_HOME" "$FIXTURES" "$HOME/Applications"
test -x "$APP/Contents/MacOS/AppShelf"
test ! -e "$APP_CLONE"
test "$QA_HOME" != "$HOME"
test ! -e "$QA_HOME/Library/Application Support/AppShelf"
git rev-parse HEAD | tee "$EVIDENCE/source-commit.txt"
git status --short > "$EVIDENCE/source-status.txt"
git diff --binary | shasum -a 256 | tee "$EVIDENCE/source-diff-sha256.txt"
ditto milestone-zero/HardwareSample.xcodeproj "$FIXTURES/QA Sample.xcodeproj"
ditto milestone-zero/HardwareSample "$FIXTURES/HardwareSample"
sed -i '' 's|container:HardwareSample.xcodeproj|container:QA Sample.xcodeproj|g' "$FIXTURES/QA Sample.xcodeproj/xcshareddata/xcschemes/HardwareSample.xcscheme"
xcodebuild -list -json -project "$FIXTURES/QA Sample.xcodeproj" > "$EVIDENCE/fixture-schemes.json"
ditto "$APP" "$APP_CLONE"
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $QA_BUNDLE_ID" "$APP_CLONE/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleDisplayName $QA_DISPLAY_NAME" "$APP_CLONE/Contents/Info.plist" 2>/dev/null || /usr/libexec/PlistBuddy -c "Add :CFBundleDisplayName string $QA_DISPLAY_NAME" "$APP_CLONE/Contents/Info.plist"
/usr/libexec/PlistBuddy -c 'Add :LSEnvironment dict' "$APP_CLONE/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Add :LSEnvironment:CFFIXED_USER_HOME string $QA_HOME" "$APP_CLONE/Contents/Info.plist"
ORIGINAL_SHA="$(shasum -a 256 "$APP/Contents/MacOS/AppShelf" | awk '{print $1}')"
test "$(shasum -a 256 "$CLONE_EXECUTABLE" | awk '{print $1}')" = "$ORIGINAL_SHA"
test "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$APP_CLONE/Contents/Info.plist")" = "$QA_BUNDLE_ID"
test "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleDisplayName' "$APP_CLONE/Contents/Info.plist")" = "$QA_DISPLAY_NAME"
test "$(/usr/libexec/PlistBuddy -c 'Print :LSEnvironment:CFFIXED_USER_HOME' "$APP_CLONE/Contents/Info.plist")" = "$QA_HOME"
printf 'source=%s\nsource_bundle_id=%s\nsha256=%s\nclone=%s\nclone_bundle_id=%s\ndisplay_name=%s\nhome=scratch/home\n' "$(basename "$APP")" "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$APP/Contents/Info.plist")" "$ORIGINAL_SHA" "$(basename "$APP_CLONE")" "$QA_BUNDLE_ID" "$QA_DISPLAY_NAME" | tee "$EVIDENCE/identity.txt"
open -n "$APP_CLONE"
```

## Doctor

Resolve the clone by its exact executable path, never the common app name or PID from `open`. Wait for its window, then run:

```sh
APP_PIDS="$(for pid in $(pgrep -x AppShelf || true); do lsof -a -p "$pid" -d txt -Fn 2>/dev/null | sed -n 's/^n//p' | grep -Fx "$CLONE_EXECUTABLE" >/dev/null && printf '%s\n' "$pid"; done || true)"
test "$(printf '%s\n' "$APP_PIDS" | sed '/^$/d' | wc -l | tr -d ' ')" = 1
APP_PID="$APP_PIDS"
kill -0 "$APP_PID"
test "$(shasum -a 256 "$APP/Contents/MacOS/AppShelf" | awk '{print $1}')" = "$ORIGINAL_SHA"
test "$(shasum -a 256 "$CLONE_EXECUTABLE" | awk '{print $1}')" = "$ORIGINAL_SHA"
test "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$APP_CLONE/Contents/Info.plist")" = "$QA_BUNDLE_ID"
test "$(/usr/libexec/PlistBuddy -c 'Print :LSEnvironment:CFFIXED_USER_HOME' "$APP_CLONE/Contents/Info.plist")" = "$QA_HOME"
printf 'pid=%s executable_matches_clone=true\n' "$APP_PID" | tee "$EVIDENCE/doctor.txt"
```

Using the available native computer-use harness, inventory apps and bind only the unique `$QA_BUNDLE_ID` and `$QA_DISPLAY_NAME`; require exactly one match and the executable above. On the initial launch, confirm a usable window with an empty Projects list and no selected device. If the isolated library exists, it must be valid JSON with empty `projects` and null or absent `selectedDevice`; an absent file requires the visible empty-state check. Stop on ambiguity or failure. Never copy the user's library. After restarting the clone, repeat the process and identity checks and bind to its new PID before input; retain the state created during verification.

## Drive

Use the harness's accessibility tree, visible control labels, and keyboard input; do not call internal actions. Follow each applicable feature map entry. Capture actions and resulting state, including persisted state in the isolated home when applicable. Prefer accessibility identifiers or labels over coordinates. The real GUI paths establish observable behavior; fixture tests cover only their mocked boundaries. If the target or a naturally occurring state is unavailable, report it as unverified.

## Evidence

Save numbered screenshots and a short sanitized transcript in `$EVIDENCE`, outside the scratch home. Include the candidate commit, dirty diff hash and status, executable hash, clone identity, doctor result, actions, visible outcomes, counts, timestamps and limitations. Redact device IDs, personal paths and unrelated app names. Confirm side effects in the isolated library without copying it to evidence. Before cleanup rerun doctor and compare both `git rev-parse HEAD` and `git diff --binary | shasum -a 256` with the recorded values. Retain evidence even after failure. Avoid reporting a fixture test as hardware coverage.

## Cleanup

Quit the clone through its UI if it is running. Cleanup also works if launch or doctor failed before assigning `APP_PID`. Check the exact clone executable before terminating any recorded PID. Never kill by process name. If a required scratch value or process identity cannot be established, stop and report instead of deleting anything.

```sh
test -n "${QA_ROOT:-}" && test -n "${QA_SUFFIX:-}" && test -n "${APP_CLONE:-}" && test -n "${CLONE_EXECUTABLE:-}" && test -n "${EVIDENCE:-}"
[[ "$QA_ROOT" =~ '^/tmp/appshelf-verify\.[[:alnum:]]{6}$' ]]
[[ "$EVIDENCE" =~ '^/tmp/appshelf-verify-evidence\.[[:alnum:]]{6}$' ]]
test -d "$EVIDENCE"
test "$QA_SUFFIX" = "$(basename "$QA_ROOT" | tr -cd '[:alnum:]')"
test "$APP_CLONE" = "$HOME/Applications/AppShelf-QA-$QA_SUFFIX.app"
test "$CLONE_EXECUTABLE" = "$(python3 -c 'import os,sys; print(os.path.realpath(sys.argv[1]))' "$APP_CLONE/Contents/MacOS/AppShelf")"
if [ -n "${APP_PID:-}" ] && kill -0 "$APP_PID" 2>/dev/null; then
  if kill -0 "$APP_PID" 2>/dev/null && lsof -a -p "$APP_PID" -d txt -Fn 2>/dev/null | sed -n 's/^n//p' | grep -Fx "$CLONE_EXECUTABLE" >/dev/null; then
    kill "$APP_PID" 2>/dev/null || true
  fi
  for _ in {1..20}; do
    kill -0 "$APP_PID" 2>/dev/null || break
    sleep 0.1
  done
fi
if pgrep -x AppShelf >/dev/null; then
  for pid in $(pgrep -x AppShelf); do
    if ! PROCESS_FILES="$(lsof -a -p "$pid" -d txt -Fn 2>/dev/null)"; then
      if kill -0 "$pid" 2>/dev/null; then
        printf 'process identity uncertain; do not remove clone\n' >&2
        false
      fi
      continue
    fi
    if printf '%s\n' "$PROCESS_FILES" | sed -n 's/^n//p' | grep -Fx "$CLONE_EXECUTABLE" >/dev/null; then
      printf 'clone still running; do not remove it\n' >&2
      false
    fi
  done
fi
rm -rf "$APP_CLONE" "$QA_ROOT"
test -d "$EVIDENCE"
printf 'retained_evidence=%s\n' "$EVIDENCE"
```

For ongoing maintenance use `/maintain-verification-skill`.
