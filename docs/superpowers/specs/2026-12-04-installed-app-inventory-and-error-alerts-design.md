# AppShelf installed-app inventory and error alerts

**Status:** Approved by the user on 2026-12-04; retry behavior amended by the user on 2026-12-06
**Date:** 2026-12-04 (amended 2026-12-06)
**Requested by:** AppShelf owner

This approved amendment changes the first milestone only within the boundary below.

## Approval boundary

Before this amendment was approved, the scope in [the Mac app specification](../../mac-app-spec.md), [the implementation plan](../plans/2026-12-03-mac-app.md), and [the usage guide](../../mac-app-usage.md) required preserving installed apps after a free-account-limit error and did not offer app removal.

This approval supersedes only those two policy points, and only to allow the single-app, user-confirmed recovery flow described below after Apple explicitly reports the free-account app limit during Build & Install or Renew & Install. It does not authorize automatic cleanup, removal for any other error, removal during cancellation or renewal setup, or slot swapping. Existing in-place renewal, cancellation, credential, network, source-preservation, privacy, and hardware-validation boundaries remain in force.

The affected clauses in the canonical specification and usage guide, along with the [change-specific implementation plan](../plans/2026-12-04-installed-app-inventory-and-error-alerts.md), must stay synchronized before implementation begins. The original first-milestone plan remains a historical record; the change-specific plan controls this amendment.

## Decision summary

AppShelf will persist the latest successful installed-app observation for each paired iPhone locally, keyed by stable device identifier. Each observation includes its time and installed app identifiers, with display name, version, or other metadata only when available. A failed refresh never replaces the last successful observation.

The selected phone can be refreshed on request. Cached inventory remains visible as last observed and stale when it is no longer current. A project's installed status comes only from the selected phone's inventory. Before any removal, AppShelf queries that same phone again immediately after the user confirms the specific app.

Only an explicit Apple free-account app-limit error from Build & Install or Renew & Install can start the recovery flow. The user chooses exactly one app, sees a warning that removal deletes its local data, and confirms. AppShelf re-queries the same phone immediately before removal, removes only that app, verifies its absence, and automatically resumes the same pending operation once. It does not retry after removal/verification failure, cancellation, or device change, and never removes another app automatically. A repeated free-account limit does not trigger another removal.

Every user-facing failure appears in a plain-language AppShelf pop-up with a useful next step. Detailed, redacted diagnostics remain in local AppShelf logs and are available through Show Details.

## Goals and boundaries

- Show the last successful installed-app observation for the selected paired iPhone and when it was observed.
- Keep observations separate by stable device identifier; never use one phone's inventory to infer another phone's state.
- Derive project installed status only from the selected phone's inventory, while keeping AppShelf installation provenance separate.
- Permit one exact app removal only in the confirmed free-account-limit recovery flow.
- Keep inventory, operation results, and diagnostics local to the Mac. Do not add cloud synchronization or external analytics.
- Do not collect or store signing credentials, private keys, account-holder details, or pairing secrets.
- Keep actual device identifiers or names, Team IDs, account-holder names, unrelated installed-app names or identifiers, and personal absolute home paths out of this draft, public examples, fixtures, and validation artifacts. Use synthetic fixture data.
- Keep detailed diagnostics local and redacted under the existing project rules.
- Do not perform real-device app installation or removal tests for this feature. Use fixtures for inventory, failure, removal, and retry behavior. The existing HardwareSample project remains the only approved hardware-test app for any separately authorized hardware validation.

## Installed-app inventory

The selected-device area provides an Installed Apps view with a Refresh action. It shows the observation time and the number of apps in that successful observation. Each entry shows its bundle identifier and any display name, version, or other metadata returned by the device. When no display name is available, show the bundle identifier.

A successful refresh updates only the inventory keyed to the queried device identifier. If refresh fails, preserve that device's prior successful observation and label it Last observed; do not present it as current. If there is no successful observation for the selected phone, show Unknown. The UI may display cached inventory while the phone is disconnected, but cached data never enables removal.

Retain the current 120-second freshness rule for display. A successful observation for the selected phone is current only while its age is nonnegative and less than 120 seconds. Older observations, failed refreshes, and observations for a different selected phone are stale or unavailable.

Project status is derived from the selected phone's inventory only:

- Installed (observed) when the selected phone's current inventory contains the project's bundle identifier.
- Not installed (observed) when that current inventory does not contain it.
- Last observed installed or Last observed absent when the selected phone's latest successful inventory is stale.
- Unknown when no successful inventory exists for the selected phone.

Changing the selected phone changes the inventory used for project status. The last AppShelf-verified artifact, digest, and signing-expiry provenance remain a separate record; inventory presence does not claim that AppShelf installed the currently observed artifact.

## Free-account-limit recovery

The recovery flow is available only when Apple explicitly reports its free-account app limit as a failure during Build & Install or Renew & Install. A local prediction, a generic signing failure, a different build/install error, a launch failure, or a cancellation does not qualify.

1. Preserve the failed operation result and its diagnostic log. Query the phone used by that failed operation. On a successful query, offer Review Installed Apps and display that refreshed inventory. If the query fails, show a plain-language alert explaining that the inventory could not be refreshed; cached data may be labeled Last observed, but removal is unavailable.
2. Let the user select exactly one installed app. Do not preselect an app or allow multi-selection. Identify the selected app clearly enough to distinguish it, including its bundle identifier and available display metadata.
3. Show a confirmation alert naming the selected app and explaining that removal permanently deletes its local data. Cancel leaves every installed app unchanged.
4. After confirmation and immediately before issuing removal, query the same phone again. Verify the stable device identifier is unchanged and that the exact selected bundle identifier is still present in the new response. If the device changes, the query fails, the entry is absent, or the result is ambiguous, stop without removing anything and explain the next safe action.
5. Remove only the selected bundle identifier from that device. Do not remove a second app in the recovery flow. After the removal command succeeds, query the device again. Report removal as confirmed only when the refreshed inventory shows the selected app is absent.
6. After a fresh post-removal query verifies absence, report the updated inventory and automatically resume the same pending operation once. If the retry fails, show the ordinary operation failure and details. If Apple reports the same limit again, do not offer another removal in that recovery attempt.

The recovery is bound to the phone used by the failed operation. A selected-device change or identity mismatch aborts pending cleanup. Browsing the inventory outside this recovery flow has no removal action.

## User-facing errors and diagnostics

Every user-facing failure—including project access or trust, local persistence, device discovery or lock state, Xcode availability, build, signing, install, launch, inventory refresh, and removal—uses a modal AppShelf alert. Each alert includes:

- A short title naming the failed stage.
- A plain-language explanation of what happened.
- A concrete next step the user can take.
- Dismiss and, when a local diagnostic exists, Show Details.

Show Details reveals the local redacted diagnostic log through AppShelf's existing log-access behavior. Raw command output, long stack traces, credentials, or pairing secrets do not appear as the alert's primary message. Failures that occur before a command runs still receive a useful alert; when no technical log exists, the alert provides the next step without offering Show Details. Cancellation remains a distinct status, not a failure alert.

## Local data and migration

Advance the versioned local library schema and migrate existing version 1 data atomically, preserving projects, bookmarks, selected device, last operation, and installation provenance. Add a per-device inventory collection keyed by stable device identifier. Each stored snapshot contains its successful observation time and app entries with bundle identifiers and available metadata. Do not overwrite a successful snapshot with a failed query.

Keep selected-device connection observations separate from installed-app inventory. Store no redundant device name in the inventory key. Preserve existing local-only storage and redacted-log rules.

## Failure and recovery rules

- A failed inventory query preserves the last successful snapshot and cannot enable removal.
- A disconnected, locked, changed, or mismatched phone cannot proceed to removal.
- A failed second query or a missing or ambiguous selected entry aborts before the removal command.
- A removal command failure does not claim the app was removed. Mark the inventory stale until a successful refresh.
- A failed post-removal query or a query that still shows the app does not confirm removal and does not start the retry.
- Only confirmed removal plus successful absence verification starts the one automatic retry.
- Any error other than Apple's qualifying free-account-limit error, and every cancellation or launch failure, stops without offering cleanup.
- Dismissing the recovery flow leaves installed apps unchanged and keeps the original failure and log accessible from the Activity area.

## Validation criteria

- Fixture-based coverage persists and reloads a successful inventory under the correct device identifier and verifies version 1 migration preserves existing local data.
- Fixtures verify device switching never treats another phone's inventory as current and exercise current, stale, absent, and unknown project states.
- Only the explicit Apple free-account-limit result from Build & Install or Renew & Install opens recovery; all other errors and cancellation do not.
- Fixtures verify refresh-before-review, exactly one explicit selection, the local-data warning, cancel-without-removal, the second query after confirmation, stable device identity, exact bundle-identifier presence, removal of only the selected app, and post-removal verification.
- Fixtures verify that failure, stale cache, device change, missing or ambiguous entries, removal error, or unsuccessful post-removal verification prevents removal or retry as applicable.
- Confirmed removal plus successful absence verification starts one automatic retry; a repeated limit does not trigger another removal in the same recovery attempt.
- Every user-facing failure presents a plain-language alert with a next step, and Show Details opens a redacted local diagnostic when available.
- Use synthetic fixture identifiers and metadata. Do not test app installation or removal against a real iPhone for this feature.
- Existing project, build, install, renewal, provenance, cancellation, and hardware-validation behavior retains its approved boundaries.
