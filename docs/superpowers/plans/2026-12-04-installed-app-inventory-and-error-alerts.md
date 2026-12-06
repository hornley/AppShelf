# AppShelf installed-app inventory and error alerts implementation plan

**Status:** Approved for implementation by the user's explicit workflow-implementation request on 2026-12-04
**Spec approval:** User approved the written spec on 2026-12-04

## Scope and authority

This is an additive plan for the approved [installed-app inventory and error alerts spec](../specs/2026-12-04-installed-app-inventory-and-error-alerts-design.md), with the user's 2026-12-06 amendment that confirmed removal automatically resumes the pending operation once. The existing [first-milestone plan](2026-12-03-mac-app.md) remains the record of that work. This plan controls the inventory, single-app free-limit recovery, and error-alert changes and supersedes only conflicting no-removal/free-limit statements for these features.

Follow the existing project guidance in AGENTS.md. Keep all device inventory, operation data, and diagnostics local. Use synthetic fixture values in tests and documentation. Do not perform app installation or removal tests on a real iPhone for this feature. HardwareSample remains the only approved hardware-test app for any separately authorized validation.

The plan does not authorize issue creation, staging, commits, pushes, pull requests, merges, deployment, or changes to signing and network settings.

## Goal

Persist each paired phone's last successful installed-app inventory by stable device identifier, show current and last-observed status accurately, permit one user-confirmed app removal only after Apple's explicit free-account app-limit error during Build & Install or Renew & Install, and present every user-facing failure in a plain-language alert with a useful next step and local redacted details.

## Shared implementation rules

- A failed device query never replaces the last successful inventory.
- Project installed status comes only from the selected phone's inventory. Keep AppShelf installation provenance separate.
- Use the current 120-second window for current/stale display. Removal always requires a fresh query immediately after confirmation.
- Recovery requires Apple's explicit free-account app-limit result from Build & Install or Renew & Install. Do not infer the limit from local state or a generic signing error.
- Remove only the single selected bundle identifier from the same device after a second query confirms its presence. Verify the result with a post-removal query.
- After successful post-removal verification, automatically resume the same pending Build & Install or Renew & Install once. Never retry after a failure, cancellation, device change, or unverified removal, and never remove another app automatically. If the one retry reaches the same limit, do not offer another removal in that recovery attempt.
- Use local fixtures for all inventory and removal behavior. No app removal, installation, or inventory hardware validation is part of this feature plan.

## Tasks

### Task 1: Add the per-device inventory model and safe persistence migration

**Owner:** Coding worker, GPT-6 Luna, Medium. **Depends on:** None.

**Files:** AppShelf/Domain/LibraryModels.swift, AppShelf/Domain/ServiceContracts.swift, AppShelf/Projects/ProjectLibraryStore.swift, AppShelfTests/ProjectLibraryStoreTests.swift, and focused inventory-policy tests.

- [ ] Add a persisted inventory snapshot keyed by stable device identifier. Store the successful observation time and app entries with required bundle identifiers and optional display name, version, and metadata returned by the device. Do not duplicate the device name in the inventory key.
- [ ] Store at most the latest successful observation per device. Preserve a prior successful snapshot when a query fails.
- [ ] Extend the versioned library schema and migrate version 1 atomically while preserving projects, bookmarks, selected device, last operation, and installation provenance.
- [ ] Extend the device service contract to support listing apps and removing one exact bundle identifier from one exact device. Keep the contract injectable for fixture tests.
- [ ] Test persistence across reload, v1 migration, write failure preservation, device isolation, and current/stale/unknown policy. Use synthetic identifiers and metadata only.

**Acceptance:** Each device's last successful inventory survives restart; a failed query cannot overwrite it; migration preserves existing user state.

### Task 2: Implement installed-app inventory and exact removal at the device boundary

**Owner:** Coding worker, GPT-6 Luna, Medium. **Depends on:** Task 1.

**Files:** AppShelf/Devices/PairedDeviceService.swift and AppShelfTests/PairedDeviceServiceTests.swift.

- [ ] Parse bundle identifier and available display metadata from the device's installed-app response.
- [ ] Implement removal using the requested device identifier and exact selected bundle identifier. Do not accept a project row, app name, or stale cached inventory as the removal target.
- [ ] Keep command execution within the existing safe process contract and redact sensitive diagnostic output.
- [ ] Use fake command responses to test inventory parsing, exact device/app arguments, malformed or incomplete results, and command failures. Do not query or mutate a real phone.

**Acceptance:** The adapter can return fixture inventory and target exactly one app on exactly one device; failures remain explicit and do not modify the cache.

### Task 3: Map failures to friendly alerts and local redacted details

**Owner:** Coding worker, GPT-6 Luna, Medium. **Depends on:** Task 1.

**Files:** AppShelf/Operations/OperationError.swift, AppShelf/Operations/FailureLogStore.swift, AppShelfTests/OperationErrorTests.swift.

- [ ] Classify Apple's explicit free-account app-limit result separately from general build, signing, install, launch, device, project, persistence, inventory, and removal failures. Only Build & Install and Renew & Install can start recovery.
- [ ] Give each failure a short plain-language message and useful next step. Do not present raw Apple or command output as the primary alert text.
- [ ] Keep detailed diagnostics in local AppShelf logs, applying the existing redaction rules. Preserve Show Details access when a diagnostic exists.
- [ ] Add fixtures for every failure category, limit classification, absent diagnostics, and redaction. Keep real device identity, team/account-holder information, unrelated installed-app identities, secrets, and personal absolute paths out of fixture output.

**Acceptance:** Every failure has a user-facing explanation and next step; only the explicit qualifying limit result is eligible for recovery; details remain local and redacted.

### Task 4: Coordinate the one-app recovery and explicit retry

**Owner:** Coding worker, GPT-6 Luna, Medium. **Depends on:** Tasks 2 and 3.

**Files:** AppShelf/Operations/BuildCoordinator.swift and AppShelfTests/BuildCoordinatorTests.swift.

- [ ] Preserve the failed operation result and diagnostic before starting recovery. After a qualifying error, query the phone used by that operation. If the query fails, leave the inventory cache intact and expose no removal action.
- [ ] Return the refreshed inventory for user review and accept exactly one explicit app selection and confirmation from the UI.
- [ ] Immediately after confirmation and before removal, query the same device again. Abort if the stable device identifier changed, the query failed, the selected bundle identifier is absent, or the result is ambiguous.
- [ ] Remove only the selected bundle identifier, then query again. Confirm removal only when the refreshed inventory shows that app absent. A failed removal or verification query does not start the retry.
- [ ] Automatically consume the one retry only after confirmed removal and successful post-removal absence verification. Suppress cleanup if that retry reaches the free-account limit again within the same recovery attempt.
- [ ] Test query ordering, device mismatch, missing/ambiguous app, cancellation before confirmation, exact removal target, command failure, post-removal verification, and retry gating with fakes.

**Acceptance:** No failure path removes from stale data; each eligible recovery removes at most one confirmed app; retry starts automatically only after verified removal and at most once.

### Task 5: Integrate inventory, project status, alerts, and recovery in SwiftUI

**Owner:** Coding worker, GPT-6 Luna, Medium. **Depends on:** Tasks 1–4.

**Files:** AppShelf/AppContainer.swift, AppShelf/Views/LibraryView.swift, AppShelf/Views/ProjectRowView.swift, AppShelf/Views/ActivityView.swift, and a focused installed-app inventory view with its UI tests or fixtures.

- [ ] Add an Installed Apps view for the selected device with Refresh, entry count, observation time, and available app metadata. Show cached results as Last observed when stale or after refresh failure.
- [ ] Derive project status only from the selected device's inventory: current observed installed/absent, stale last observed installed/absent, or unknown. Do not replace AppShelf installation provenance.
- [ ] Present every user-facing failure as a modal plain-language alert with a concrete next step. Add Show Details when a local diagnostic exists.
- [ ] For a qualifying limit error, show Review Installed Apps only after the selected device has been refreshed successfully. Require exactly one selection, show the local-data deletion warning, and require explicit confirmation.
- [ ] After confirmed removal, show the updated inventory and automatically resume the pending operation once. Keep removal unavailable outside this recovery path.
- [ ] Provide accessible labels, keyboard navigation, readable stale/error states, and no automatic cleanup. Retry only follows confirmed removal and successful verification.

**Acceptance:** The UI distinguishes current, stale, and unknown data; users can identify and confirm exactly one app before removal; all failures expose a useful next step and optional local details.

### Task 6: Run fixture-based validation and record the result

**Owner:** Validation coordinator, GPT-6 Luna. **Depends on:** Task 5.

**Files:** AppShelfTests and a feature-focused section in docs/mac-app-validation.md.

- [ ] Run these project commands from the repository root after integration:

      xcodebuild -project AppShelf.xcodeproj -scheme AppShelf -destination 'platform=macOS' -derivedDataPath /tmp/AppShelf-MacApp/DerivedData build
      xcodebuild -project AppShelf.xcodeproj -scheme AppShelf -destination 'platform=macOS' -derivedDataPath /tmp/AppShelf-MacApp/DerivedData test
- [ ] Exercise inventory refresh, device switching, project status, error alerts, limit gating, explicit selection and confirmation, the second query, exact removal, post-removal verification, automatic retry, and retry-once gating with fixtures.
- [ ] Run the local Mac app only as needed to inspect UI behavior using fixture-driven states. Do not install or remove apps, query installed apps, or alter settings on a real iPhone for this feature.
- [ ] Record exact automated results and clearly distinguish fixture evidence from hardware evidence. Do not add personal device values or unrelated installed-app identities to the record.

**Acceptance:** Required build/tests pass, fixture results cover every recovery boundary, and no hardware installation/removal operation is performed.

### Task 7: Independent integrated review

**Owner:** Review worker, GPT-6.1 Sol, Low. **Depends on:** Task 6.

**Files:** Read-only review of the complete diff, the approved spec, canonical Mac app spec, usage guide, and validation record.

- [ ] Check the diff against the approved one-app recovery and error-alert behavior, especially the immediate pre-removal query, device binding, retry only after verified removal, and no second removal in one recovery attempt.
- [ ] Check migration safety, redacted local logs, selected-device status derivation, accessible UI states, and fixture-only validation.
- [ ] Return findings with file and line references. Route required changes through the owning worker and review affected files again.
- [ ] Acceptance: no unresolved spec contradiction, unsafe removal path, privacy regression, or unvalidated required behavior.

## Dependency order

Task 1 → (Tasks 2 and 3 in parallel) → Task 4 → Task 5 → Task 6 → Task 7.

Tasks 2 and 3 have exclusive file ownership and can run together after Task 1 defines the shared model and contracts. Keep later tasks queued until dependencies are complete. Integration and all shared-state actions remain under one coordinator.

For implementation, use the workflow-implementation stage and delegate code changes to the assigned coding workers. Preserve the existing rule that implementation tasks receive specification review and code-quality review before dependent integration. This plan does not start implementation.
