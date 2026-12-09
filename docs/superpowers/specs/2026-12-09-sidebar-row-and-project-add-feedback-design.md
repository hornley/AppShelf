# Sidebar row interaction and project-add feedback

**Issue:** [#8 — Improve sidebar row interaction and project addition feedback](https://github.com/hornley/AppShelf/issues/8)

**Status:** Spec and implementation plan approved by the user on 2026-12-09; implementation is in progress.

## Intent

Make sidebar rows respond across their full visible width, make the selected project easy to identify, and report the result of adding a project.

## User-facing behavior

- Every **On this iPhone** row is clickable across its full visible width and height. Clicking its trailing blank area selects the same app as clicking its name or bundle identifier.
- Every **Projects** row is clickable across its full visible width and height. Clicking its trailing blank area selects the project and shows its details.
- The selected project row uses both a full-row accent fill and a slim leading accent rail with a stronger project label. This selection remains visible while its details are shown. The existing installed-app selection remains distinct and continues to use its accent fill.
- Project addition reports its state beside **Add Project**. Once the user chooses a location, the status shows a progress indicator while AppShelf inspects and saves the project, then shows the project name on success or a concise failure message with access to diagnostic details when available. The control is disabled during an active add. Status remains visible until another add begins.
- Canceling the project picker does not show an add result. Selecting an already-listed project reports that it is already in the library instead of failing silently or adding a duplicate.
- Status and selection remain accessible through VoiceOver and keyboard navigation.

## Design and boundaries

Keep the existing SwiftUI sidebar, `InstalledAppsView`, `ProjectLibraryViewModel`, and `AddProjectView`. Give each row button an explicit full-width layout and rectangular hit shape. Keep selection in the existing `LibrarySelectionState`; present the project selection style on the complete row rather than changing project identity or navigation rules.

Represent project addition as explicit in-progress, successful, already-present, and failed states owned by the project library model. Show those states next to the existing add control. Preserve diagnostic-log generation for failures and make its details reachable from the inline failure state.

Do not change project trust, project inspection rules, build/install/open behavior, device selection, installed-app inventory freshness, signing, or network behavior. Adding a project must not trigger a phone operation.

## Acceptance criteria

1. Clicking the leading content or trailing blank region of a visible installed-app row selects that app.
2. Clicking the leading content or trailing blank region of a visible project row selects that project.
3. The selected project displays the accent fill, leading accent rail, and stronger label across the complete row.
4. After project selection in the file picker, the UI shows progress through inspection and persistence, followed by a visible success or failure result beside **Add Project**.
5. An already-listed project produces an explicit already-present result without creating a duplicate. Canceling the picker does not show success or failure.
6. Focused tests cover add-state outcomes and the UI selection state. Visible Mac app QA verifies the full-width hit targets, selected-project treatment, and add progress/success/failure behavior using temporary test projects that are removed from the library after the run.
7. Existing trust and device-operation boundaries remain unchanged; QA performs no phone app install, launch, removal, or network change.

## Validation

Run the repository's macOS build and test commands on the integrated result. Use the visible AppShelf macOS app for the impacted row and project-add paths. Use a temporary copy or fixture outside the user's saved project locations for project-add QA, remove only the temporary library entry created by that run, and preserve all existing projects and evidence.
