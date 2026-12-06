# Project update check implementation plan

**Issue:** [#2 — Check for updates to imported Xcode projects](https://github.com/hornley/AppShelf/issues/2)
**Specification:** [Project update checking](../specs/2026-12-05-project-update-check-design.md)
**Specification approval:** Approved by the user on 2026-12-05.

## Scope

Implement the approved project update check: a manual action in Project
Details, a check when the library opens, and a check every 60 minutes while
AppShelf remains open. Refresh only the selected scheme/configuration's
inspected bundle identity. Show unknown status and a useful next step if a
fresh identity cannot be established. Do not build, install, remove apps,
change source projects, persist new project settings, or alter installation
provenance. Use fixtures; no device operation is needed.

## Tasks

### Task 1: Implement refresh state, manual UI, and the hourly schedule

**Owner:** Coding worker, GPT-6 Luna, Medium. **Depends on:** None.

**Files:** `AppShelf/Projects/ProjectLibraryViewModel.swift`,
`AppShelf/Projects/ProjectSettingsView.swift`, `AppShelf/Views/LibraryView.swift`,
`AppShelf/Views/ProjectRowView.swift`, and a focused new
`AppShelfTests/ProjectUpdateCheckTests.swift`.

- [x] Add a forced inspection path that bypasses the in-memory cache, resolves
  the existing bookmark, and validates the exact selected scheme and
  configuration without selecting a fallback.
- [x] Represent a valid refreshed bundle ID and an unknown identity with a
  useful next step. Clear the old identity after any failed refresh so status
  cannot fall back to stale data. Guard asynchronous results so an older check
  cannot overwrite a newer request or a different current project selection.
- [x] Add **Check for Updates** to Project Details with progress and a clear
  success/failure result. Keep automatic failures quiet; show actionable
  unknown status on the project row.
- [x] Run a cancellable task when the library opens: check once immediately,
  then check every 60 minutes while the view remains active. Recheck all
  imported projects, including projects not currently visible in the list.
- [x] Keep the refresh read-only and transient. Do not mutate persisted
  `TrustedProject` settings, `lastInstallation`, source files, device inventory,
  or call build/install/removal services.
- [x] Add fixture tests for changed bundle ID and status derivation, selected
  scheme/configuration missing, empty identity, ambiguous/unreadable
  inspection, no stale fallback, request ordering, and unchanged persisted
  settings/provenance.

**Acceptance:** Manual, launch, and hourly checks use fresh inspection results;
failed inspection becomes actionable unknown; no build/device/persistence side
effect is introduced.

### Task 2: Update product documentation

**Owner:** Coordinator. **Depends on:** None; follows the approved specification
and has exclusive documentation-file ownership.

**Files:** `docs/mac-app-spec.md`, `docs/mac-app-usage.md`.

- [x] Add the manual, launch, and 60-minute update checks to the included
  behavior and interface sections.
- [x] Explain how an unknown project identity is resolved and state that the
  check does not build, install, remove apps, change source, or rewrite
  installation provenance.

**Acceptance:** Canonical spec and usage guide describe the shipped behavior
without implying that closed AppShelf performs background work.

### Task 3: Independent task reviews

**Owner:** Validation coordinator. **Depends on:** Tasks 1 and 2.

- [x] Request specification-compliance review using GPT-6.1 Sol, Low.
- [x] After compliance passes, request code-quality review using GPT-6.1 Sol,
  Low.
- [x] Route findings to the implementation worker as bounded fixes and repeat
  the relevant review until both gates pass.

**Acceptance:** No stale identity fallback, unwanted side effect, missing
acceptance criterion, or correctness concern remains.

### Task 4: Integrated review, checks, and validation record

**Owner:** Validation coordinator. **Depends on:** Tasks 1–3.

**Files:** Full change diff and `docs/mac-app-validation.md`.

- [x] Run final integrated review against the approved specification and plan.
- [x] Run the documented macOS build and XCTest commands from the repository
  root:

      xcodebuild -project AppShelf.xcodeproj -scheme AppShelf -destination 'platform=macOS' -derivedDataPath /tmp/AppShelf-MacApp/DerivedData build
      xcodebuild -project AppShelf.xcodeproj -scheme AppShelf -destination 'platform=macOS' -derivedDataPath /tmp/AppShelf-MacApp/DerivedData test

- [x] Record exact check results in the validation record. Do not perform
  physical-device operations for this feature.

**Acceptance:** Final review passes, build and tests pass, and validation
documentation reflects only checks actually run.

## Dependency order

Tasks 1 and 2 can run in parallel because their file ownership is disjoint.
Then Task 3 → Task 4. Task 1 is a single coding task because its view model,
timer lifecycle, row state, and manual control are closely coupled. Keep
implementation, review, and validation under coordinator control. This plan
does not authorize publishing, opening a pull request, merging, or deployment.
