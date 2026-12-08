# Managed apps in the iPhone inventory Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use `workflow-implementation`. Keep all code changes delegated to one implementation worker. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Show every unique app in the selected iPhone inventory, including apps represented by projects, and route managed app selections to their project details.

**Architecture:** `InstalledAppsView` displays the complete deduplicated device inventory and reports row selections to `LibraryView`. `LibraryView` resolves the selected bundle identifier against inspected project identities, selects the matching project when one exists, and preserves the current unmanaged-app detail flow otherwise.

**Tech Stack:** Swift 6, SwiftUI, XCTest, Markdown.

---

## Files

- Modify `AppShelf/Views/InstalledAppsView.swift` to retain all distinct inventory bundle IDs, present an accurate empty state, and delegate row selection.
- Modify `AppShelf/Views/LibraryView.swift` to route managed app selection to project details, including when project inspection completes after the user selects a row.
- Modify `AppShelfTests/InstalledAppsViewTests.swift` to cover managed and unmanaged visibility, deduplication, and bundle-to-project routing.
- Modify `docs/mac-app-spec.md` and `docs/mac-app-usage.md` to document that the list includes managed apps and that selecting one opens its project.
- Keep the approved behavior record in `docs/superpowers/specs/2026-12-08-managed-apps-in-inventory-design.md`.

## Task 1: Show and route every installed app

**Owner:** Implementation worker, GPT-6 Luna, Medium. **Depends on:** Approved design and spec. **Acceptance:** Managed apps remain visible in the device list and select their matching project; unmanaged apps keep their current detail behavior.

- [ ] **Step 1: Update the inventory visibility test.** Replace `testInventoryHidesManagedProjectsAndDuplicateBundleIDs` with this behavior assertion. Keep the current method signature for this first run so it compiles and fails on the old filtering behavior.

  ```swift
  func testInventoryShowsManagedProjectsAndDeduplicatesBundleIDs() {
      let duplicate = InstalledApp(bundleID: app.bundleID, displayName: "Duplicate")
      let outside = InstalledApp(bundleID: "outside.app", displayName: "Outside")
      let apps = [app, duplicate, outside]

      XCTAssertEqual(InstalledAppsView.visibleApps(apps, managedBundleIDs: [app.bundleID]), [app, outside])
  }
  ```

- [ ] **Step 2: Run the focused test and confirm the new visibility assertion fails.**

  Run: `xcodebuild -project AppShelf.xcodeproj -scheme AppShelf -destination 'platform=macOS' -derivedDataPath /tmp/AppShelf-MacApp/DerivedData test -only-testing:AppShelfTests/InstalledAppsViewTests`

  Expected before the implementation change: the updated visibility test fails because `visibleApps` still excludes the managed bundle ID.

- [ ] **Step 3: Update `InstalledAppsView`.** Remove the `managedBundleIDs` parameter and use this helper so the first app for each bundle identifier is retained:

  ```swift
  static func visibleApps(_ apps: [InstalledApp]) -> [InstalledApp] {
      var seen = Set<String>()
      return apps.filter { seen.insert($0.bundleID).inserted }
  }
  ```

  Update the visibility test to call `InstalledAppsView.visibleApps(apps)` and keep the expected result `[app, outside]`.

- [ ] **Step 4: Route selections in `LibraryView`.** Add this deterministic lookup and use it from the app selection handler:

  ```swift
  static func matchingProjectID(for bundleID: String, projects: [TrustedProject],
                                identifiers: [UUID: String]) -> UUID? {
      projects.first { identifiers[$0.id] == bundleID }?.id
  }
  ```

  ```swift
  private func selectInstalledApp(_ app: InstalledApp) {
      selectedAppBundleID = app.bundleID
      selectedProjectID = Self.matchingProjectID(for: app.bundleID,
                                                  projects: projectModel.projects,
                                                  identifiers: projectBundleIdentifiers)
  }
  ```

  Pass `selectedBundleID: selectedAppBundleID` and `onSelectApp: selectInstalledApp` to `InstalledAppsView`. When `projectBundleIdentifiers` changes, resolve an already selected app again with `matchingProjectID`; this handles an inspection that finishes after the user selects its app row. Remove the existing `onChange(of: selectedAppBundleID)` that unconditionally clears `selectedProjectID`. Keep the project-row action that clears `selectedAppBundleID` when a project is selected. If no managed project matches, set `selectedProjectID` to `nil` so the existing unmanaged app detail appears.

  Add this test with two projects that share the app's bundle identifier. It verifies that project library order determines the selection and that unmanaged apps have no matching project:

  ```swift
  func testManagedAppSelectionResolvesProjectInLibraryOrder() {
      let firstID = UUID()
      let secondID = UUID()
      let first = TrustedProject(id: firstID, name: "First", kind: .xcodeProject,
                                 bookmark: ProjectBookmark(data: Data(), displayPath: "/First.xcodeproj", isStale: false),
                                 buildSettings: ProjectBuildSettings(scheme: "App", configuration: "Debug", developmentTeam: nil))
      let second = TrustedProject(id: secondID, name: "Second", kind: .xcodeProject,
                                  bookmark: ProjectBookmark(data: Data(), displayPath: "/Second.xcodeproj", isStale: false),
                                  buildSettings: ProjectBuildSettings(scheme: "App", configuration: "Debug", developmentTeam: nil))
      let projects = [first, second]
      let identifiers = [firstID: app.bundleID, secondID: app.bundleID]

      XCTAssertEqual(LibraryView.matchingProjectID(for: app.bundleID, projects: projects, identifiers: identifiers), firstID)
      XCTAssertNil(LibraryView.matchingProjectID(for: "outside.app", projects: projects, identifiers: identifiers))
  }
  ```

- [ ] **Step 5: Update empty state and selection presentation in `InstalledAppsView`.** Change the empty message from “No unmanaged apps observed” to “No apps observed”. Replace the selection binding with `let selectedBundleID: String?` and add `let onSelectApp: (InstalledApp) -> Void`. The row button calls `onSelectApp(app)`; the selected bundle ID remains read-only and is used only for highlighting.

- [ ] **Step 6: Update project and usage documentation.** Add the inventory-list behavior to `docs/mac-app-spec.md`. In `docs/mac-app-usage.md`, remove the statement that managed bundle IDs are excluded, explain that managed apps appear in the list and open project details when selected, and retain the existing unmanaged app guidance.

- [ ] **Step 7: Run focused and integrated checks.** Run the focused `InstalledAppsViewTests`, then run:

  ```sh
  xcodebuild -project AppShelf.xcodeproj -scheme AppShelf -destination 'platform=macOS' -derivedDataPath /tmp/AppShelf-MacApp/DerivedData build
  xcodebuild -project AppShelf.xcodeproj -scheme AppShelf -destination 'platform=macOS' -derivedDataPath /tmp/AppShelf-MacApp/DerivedData test
  git diff --check
  ```

  Expected: the Mac app builds, all XCTest cases pass, and `git diff --check` reports no whitespace errors. Do not perform iPhone inventory, install, launch, or removal operations for this change.

## Scope boundaries

- Keep device inventory freshness, stale labeling, project status derivation, and refresh behavior unchanged.
- Do not modify installed apps, device state, signing data, or network settings.
- Do not stage, commit, push, create issues or PRs, merge, or deploy.
