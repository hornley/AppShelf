# Project update checking

**Status:** Approved by the user on 2026-12-05
**Issue:** [#2](https://github.com/hornley/AppShelf/issues/2)
**Date:** 2026-12-05

## Problem

AppShelf keeps the latest `ProjectInspection` in memory. When an imported
`.xcodeproj` or `.xcworkspace` changes in place, the selected scheme and
configuration can resolve to a different `PRODUCT_BUNDLE_IDENTIFIER`, while
the installed-status row continues to use the old cached identity.

## Chosen approach

Add an explicit **Check for Updates** button in Project Details. Also check
all imported projects once when the library opens and every 60 minutes while
the library is visible. The check is read-only and is independent of build,
install, removal, and installation provenance.

For each project, the check resolves the existing security-scoped bookmark,
re-inspects the project from disk, and looks up the project's currently
selected scheme and configuration. A successful result replaces the in-memory
inspection used for identity derivation. The persisted project settings,
source project, and `lastInstallation` record are unchanged.

The update operation must not silently fall back to another scheme or
configuration. If the selected scheme or configuration is missing, the
bundle identifier is empty, the inspector reports an ambiguous or ineligible
target, or project access fails, the project identity becomes **Unknown** with
a next step explaining that the user should open Project Details or locate the
project and correct its scheme/configuration. The previous identity is never
used for installed-status derivation after a failed refresh.

Automatic checks update the row quietly so a recurring failure does not create
an alert every hour. A manually requested check reports failures through the
existing AppShelf alert style, with a useful next step and local diagnostic
details when available. A successful manual check reports the refreshed
identity, including when it changed.

## Alternatives considered

1. **Only refresh when the user opens Project Details.** Smallest change, but
   it leaves the library status stale while the app remains open.
2. **Refresh on every row render or status calculation.** This would keep data
   fresh but cause repeated `xcodebuild` inspection work and make rendering
   depend on an asynchronous side effect.
3. **Chosen: explicit refresh plus launch/hourly refresh.** It gives users an
   immediate action, bounded background work, and predictable read-only
   behavior. A per-project request token prevents an older asynchronous result
   from overwriting a newer manual check.

## Data flow and boundaries

1. `ProjectLibraryViewModel` owns the refresh operation and per-project
   identity state. It reuses `ProjectInspector.inspect` and the existing
   bookmark access rules.
2. The selected scheme/configuration is validated against the fresh
   `ProjectInspection`; no selection is changed as part of an update check.
3. `ProjectRowView` derives installed status from the refreshed identity and
   selected-device inventory. If identity state is unknown, it displays
   **Installed status unknown** and the associated next step.
4. `ProjectSettingsView` provides the manual button and shows progress/result
   state. The library view owns the cancellable launch/hourly task.
5. No device service, build coordinator, artifact inspector, or persistence
   migration is involved.

## Testing and documentation

- Add fixture-based view-model tests for a changed bundle ID, a missing
  selected scheme/configuration, an empty bundle ID, ambiguous inspection,
  unreadable project access, and a stale concurrent result.
- Verify that a refresh leaves `TrustedProject.lastInstallation` and persisted
  project settings unchanged.
- Verify that the installed-status derivation uses the refreshed bundle ID
  with the selected device's inventory.
- Update the approved Mac app specification and usage guide to document the
  manual check, launch check, hourly check, and unknown-identity behavior.
- Run the repository's documented macOS build and test commands. No physical
  device operation is required or permitted for this feature.
