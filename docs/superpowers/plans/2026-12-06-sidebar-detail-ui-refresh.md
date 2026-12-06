# AppShelf Sidebar and Detail UI Refresh Implementation Plan

> **For agentic workers:** Execute this approved task through `workflow-implementation`. Keep all edits local; do not stage, commit, push, create an issue or PR, or perform a device operation.

**Goal:** Replace the stacked AppShelf screen with the approved sidebar/detail design while preserving inventory, operation, and recovery behavior.

**Architecture:** Keep the existing SwiftUI composition, `LibraryViewModel`, per-device inventory, and `BuildCoordinator`. Add one optional project identifier to operation results and a coordinator path for safely opening an observed inventory app; compose the three selection states from those existing services.

**Tech Stack:** Swift 6, SwiftUI, Foundation, XCTest; no new dependencies.

**Spec:** [Sidebar and Detail UI Refresh Design](../specs/2026-12-06-sidebar-detail-ui-refresh-design.md)

## Global Constraints

- Keep inventory and diagnostics local to AppShelf.
- Preserve explicit project trust before build scripts can run.
- A failed or cancelled build must not continue to installation.
- Preserve the confirmed single-app recovery behavior; never remove an app without user confirmation.
- Do not install or remove an app, change network settings, or use credentials or secrets.
- Do not add project linking, app swapping, automatic cleanup, or automatic retry.
- Use existing SwiftUI, Foundation, and XCTest; add no dependencies.
- Keep all work in the current worktree and leave changes unstaged and uncommitted.

## Review Focus

- Opening an inventory entry after it was removed from the phone must stop before launch; test the fresh inventory check.
- Old library records must decode without an operation project ID; test backward-compatible decoding.
- Stale inventory must not look current in the sidebar slot meter or project dots; cover current and stale display states.
- Managed projects must not appear twice when their bundle ID exists in phone inventory; cover matching and non-matching IDs.
- The free-account-limit banner must retain the explicit recovery path and must not imply automatic removal; review its action and copy.

---

### Task 1: Implement the sidebar/detail experience

**Owner:** Coding worker, GPT-6 Luna, Medium. **Depends on:** Existing approved AppShelf and installed-app inventory plans.

**Files:** Modify `AppShelf/Domain/LibraryModels.swift`, `AppShelf/Operations/BuildCoordinator.swift`, `AppShelf/Views/LibraryView.swift`, `AppShelf/Views/ProjectRowView.swift`, `AppShelf/Views/InstalledAppsView.swift`, and `docs/mac-app-usage.md` as needed; add focused tests in `AppShelfTests/BuildCoordinatorTests.swift`, `AppShelfTests/ProjectLibraryStoreTests.swift`, or `AppShelfTests/InstalledAppsViewTests.swift`.

- [ ] Add an optional project ID to operation results and populate it for project operations. Verify records encoded before this field existed still decode.
- [ ] Add an unmanaged-app open path in `BuildCoordinator` that confirms the bundle ID is present on the selected device before launch. Do not require project provenance, build, install, or remove for this action.
- [ ] Build one sidebar with the selected device card, refresh, observed slot count/time, managed projects, and the filtered “On this iPhone” list. Keep Add Project pinned at the bottom. Show stale or unknown inventory distinctly.
- [ ] Build managed-project detail, no-selection empty state with a project-specific needs-attention card, and unmanaged-app detail. Hide inventory entries whose bundle IDs belong to managed projects. The unmanaged detail shows its bundle ID, explains its limits, and offers Open only; do not add project linking.
- [ ] In project detail, show Renew & Install as the primary action, Open beside it, and Build & Install in the more-actions menu. Show installed status and signing expiry side by side, keep installation details collapsed by default, and show a project-specific failure banner with Show Details. Keep the confirmed recovery action reachable when the free-account limit blocks installation.
- [ ] Update the usage guide for the new layout and unmanaged-app Open action.
- [ ] Add behavior checks for safe unmanaged-app opening, optional operation project ID decoding, stale/current sidebar state, and project/inventory deduplication where the existing test structure supports them.
- [ ] Run from the repository root:

  ```sh
  xcodebuild -project AppShelf.xcodeproj -scheme AppShelf -destination 'platform=macOS' -derivedDataPath /tmp/AppShelf-MacApp/DerivedData build
  xcodebuild -project AppShelf.xcodeproj -scheme AppShelf -destination 'platform=macOS' -derivedDataPath /tmp/AppShelf-MacApp/DerivedData test
  ```

  Expected: both commands succeed. Use fixtures only; do not query or mutate an iPhone.

**Acceptance:** The three detail states match the approved design; project identity and inventory freshness remain accurate; every existing install/recovery boundary remains intact; usage docs and focused tests match the UI.

## Dependency order and review

Task 1 is one coordinated change because view selection, operation identity, and unmanaged-app actions share the library experience. After implementation, run spec-compliance review, then code-quality review, then a final integrated review before running the required project commands.
