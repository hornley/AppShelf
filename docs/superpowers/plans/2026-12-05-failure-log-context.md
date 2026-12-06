# Failure log context implementation plan

**Specification:** [Failure log context](../specs/2026-12-05-failure-log-context-design.md)
**Specification approval:** Approved by the user on 2026-12-05.

## Scope

Improve context in AppShelf's existing local failure logs. Include operation
kind, UTC timestamp, stage, stable error category, device name and exact device
identifier when relevant, a fixed safe command summary, and process exit status
when available. Keep diagnostic output bounded and redacted. Do not add success
logs or a full operation timeline, change alert copy, log command arguments or
project paths, upload logs, or perform device operations.

Preserve the existing uncommitted project-update-check work in the shared
worktree. Do not stage, commit, push, create an issue or PR, merge, or deploy.

## Tasks

### Task 1: Add structured log context and path redaction

**Owner:** Coding worker, GPT-6 Luna, Medium. **Depends on:** None.

**Files:** New `AppShelf/Operations/FailureLogContext.swift`,
`AppShelf/Operations/FailureLogStore.swift`, and new
`AppShelfTests/FailureLogStoreTests.swift`.

- [x] Define typed operation-kind, error-category, device, command-summary,
  and timestamp fields for local failure records.
- [x] Format the context in the existing readable operation log with a UTC
  timestamp, stable field labels, and explicit unavailable values where
  appropriate.
- [x] Keep command summaries limited to fixed executable/subcommand labels;
  never serialize process arguments or paths.
- [x] Include the exact device identifier only in the device field and keep
  logs local under AppShelf's existing Application Support Logs directory.
- [x] Extend diagnostic redaction to remove the home path and operation-supplied
  project, build, and temporary paths without weakening existing credential,
  private-key, or provisioning-profile protections.
- [x] Preserve bounded stdout/stderr tails, redaction, atomic file writes, and
  existing failure-log behavior.
- [x] Add fixture tests for field formatting, timestamp parsing, exact device
  identifier retention, unavailable context, argument/path exclusion, local
  path redaction, and existing sensitive-data redaction.

**Acceptance:** The logger writes and safely redacts each approved context
field without relying on current or cached device state.

### Task 2: Wire context into existing failure paths

**Owner:** Coding worker, GPT-6 Luna, Medium. **Depends on:** Task 1.

**Files:** `AppShelf/Operations/OperationError.swift`,
`AppShelf/Operations/BuildCoordinator.swift`,
`AppShelf/Devices/PairedDeviceService.swift`, `AppShelf/AppContainer.swift`,
`AppShelf/Projects/ProjectLibraryViewModel.swift`,
`AppShelf/Projects/XcodeProjectInspector.swift`,
`AppShelf/Views/LibraryView.swift`, and the relevant existing tests in
`AppShelfTests/OperationErrorTests.swift`,
`AppShelfTests/PairedDeviceServiceTests.swift`,
`AppShelfTests/BuildCoordinatorTests.swift`, and
`AppShelfTests/ProjectUpdateCheckTests.swift`.

- [x] Pass explicit context at every existing failure-log call site: build and
  install, renew and install, project update check, device discovery, manual
  installed-app refresh, recovery removal, and recovery verification.
- [x] Tie device name and identifier to the request that failed; omit them when
  no device was selected and never infer them from later selection or stale
  observation.
- [x] Preserve a fixed safe command summary and process exit status when
  available. Do not derive summaries from raw arguments.
- [x] Map inventory, project inspection, device discovery, and recovery errors
  to explicit stable categories. Keep existing build, signing, install,
  launch, identity, persistence, and removal meanings.
- [x] Keep post-install verification distinguishable by operation kind plus
  stage from manual inventory refresh and recovery verification.
- [x] Keep user-facing alerts and recovery/install/removal behavior unchanged.
- [x] Add or update fixture tests for each existing log-producing path and
  verify paths and command arguments never appear in logs.

**Acceptance:** Each existing failure log identifies the operation, stage,
category, target device where applicable, safe command summary, and available
exit status without changing device-side behavior.

### Task 3: Update usage documentation

**Owner:** Coordinator. **Depends on:** None; follows the approved
specification and has exclusive documentation-file ownership.

**Files:** `docs/mac-app-usage.md`.

- [x] Explain which context appears in local failure logs and how **Show
  Details** opens them.
- [x] State that command arguments and project paths are omitted or redacted,
  while the selected device name and identifier are recorded locally for
  debugging.

**Acceptance:** The usage guide accurately describes the new fields and the
local-only, failure-only logging behavior.

### Task 4: Independent reviews

**Owner:** Validation coordinator. **Depends on:** Tasks 1–3.

- [x] Request specification-compliance review using GPT-6.1 Sol, Low.
- [x] After compliance passes, request code-quality review using GPT-6.1 Sol,
  Low.
- [x] Route findings to bounded delegated fixes and repeat the relevant review
  until both gates pass.

**Acceptance:** No approved field is missing, no command argument or local
project path leaks into logs, and no behavior or device-side effect outside the
approved scope is introduced.

### Task 5: Final review, checks, and validation record

**Owner:** Validation coordinator. **Depends on:** Task 4.

**Files:** Full change diff and `docs/mac-app-validation.md`.

- [x] Run final integrated review against the approved specification and plan.
- [x] From the repository root, run the required macOS build and test commands:

      xcodebuild -project AppShelf.xcodeproj -scheme AppShelf -destination 'platform=macOS' -derivedDataPath /tmp/AppShelf-MacApp/DerivedData build
      xcodebuild -project AppShelf.xcodeproj -scheme AppShelf -destination 'platform=macOS' -derivedDataPath /tmp/AppShelf-MacApp/DerivedData test

- [x] Record exact results in the validation record. Use fixtures only; do not
  refresh, install, launch, or remove apps on a physical iPhone.

**Acceptance:** Integrated review passes, both required checks pass, and the
validation record reflects only observed results.

## Dependency order

Tasks 1 and 3 can run concurrently because their file ownership is separate.
Task 2 waits for Task 1's context types and logger format. Task 4 waits for
Tasks 1–3; specification compliance precedes code-quality review. Task 5
follows both reviews. This plan authorizes implementation planning only; it
does not authorize an issue or pull request, publishing, merging, or deployment.
