# Managed apps in the iPhone inventory

Status: design approved by the user on 2026-12-08; awaiting written spec review.

## Goal

Show every app in the selected iPhone's observed inventory in **On this iPhone**, including apps whose projects are also in AppShelf's project library.

## Behavior

- Display each unique bundle identifier from the selected device's inventory. Do not hide an app because a managed project has the same bundle identifier.
- Selecting a managed app selects its matching project and shows that project's existing details and actions.
- Selecting an unmanaged app continues to show its installed-app details and **Open** action.
- Keep the inventory's current/stale labeling, observation time, and per-device source unchanged. Deduplicate repeated bundle identifiers as today.

## Implementation boundary

`InstalledAppsView` will present the complete deduplicated inventory. `LibraryView` will route an app selection to the matching project when its inspected bundle identifier matches; otherwise it will use the existing unmanaged-app selection. The project specification and usage guide will describe the complete inventory.

This change does not add device queries, alter inventory freshness, or perform any iPhone operation.

## Acceptance checks

- A managed app present in the selected inventory appears in **On this iPhone**.
- Selecting that row opens its matching project details.
- An unmanaged app still appears and opens its installed-app details.
- Repeated inventory entries with the same bundle identifier still appear once.
- Existing device selection, inventory freshness, and project status behavior remains unchanged.

## Alternative considered

A separate managed-app subsection would distinguish managed and unmanaged entries, but adds another grouping without changing their source or actions. A single inventory list with selection routed to project details is simpler and matches the request.
