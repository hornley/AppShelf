# AppShelf Sidebar and Detail UI Refresh

**Status:** Approved by the user on 2026-12-06 through the supplied PDF and implementation request; the user confirmed that project linking is out of scope.

## Intent

Reorganize the existing AppShelf window around one sidebar and one detail pane. Keep device state and installed-app inventory visible in the sidebar, and show actions and signing information only for the selected item. The user supplied “AppShelf – Sidebar & Detail.pdf” and accompanying descriptions as the visual and behavior reference.

## Goals

- Show the selected iPhone once, its observed connection, a refresh action, and an installed-app slot count with its observation time.
- List managed Xcode projects separately from apps found on the selected iPhone. Do not duplicate a phone app in the inventory list when its bundle ID belongs to a project in AppShelf.
- Support three detail states: a selected managed project, no selection, and an installed app outside the project library.
- For a managed project, emphasize Renew & Install, keep Build & Install in the more-actions menu, show installed status and signing expiry together, and collapse installation details by default.
- Associate an operation failure with its project so a blocked install can appear in that project's detail pane and in the empty-state attention card.
- Let an unmanaged installed app be opened after verifying that it is still installed on the selected phone. Explain that AppShelf cannot rebuild or renew it without a project.
- Keep the existing explicit, one-app confirmation flow after Apple's free-account limit error.

## Non-goals and anti-goals

- Do not implement “Link to a Project…” or persist a project-to-phone-app link.
- Do not add automatic install, retry, removal, app cleanup, or device selection behavior.
- Do not claim a live Wi-Fi connection unless device discovery reports that transport. Display inventory freshness accurately.
- Do not change signing, project trust, hardware-validation, credential, or network rules.

## Approaches

1. **Reorganize the UI and reuse existing inventory and operation services.** Add only the support needed to retain project identity on a failure and safely open an inventory app. This keeps the change inside the current AppShelf model and is the selected approach.
2. **Add project linking for unmanaged apps.** This would need project discovery or import, bundle-ID matching, and managed-action rules. The user identified it as a proposal and chose to leave it out of this pass.

## Decisions and constraints

- Count apps from the selected device's inventory toward the displayed three-slot limit. Include the inventory observation time and mark stale counts as last observed.
- Use “AppShelf won't remove an app without your confirmation” in the limit banner so it remains accurate with the approved recovery flow.
- Store an optional project ID on operation results; older library data without that field must continue to decode.
- Open an unmanaged app only after a device query confirms its bundle ID is present. Keep Build & Install and Renew & Install unavailable in that detail state.
- Use the existing SwiftUI and XCTest stack. Validate with the repository's macOS build and test commands; do not run a phone operation for this UI change.
