# Project identity and selection

## Sub-features

Import a temporary project, project selection and keyboard readability, restart consistency, and missing project identity.

## How to get to it (user POV)

From the isolated clone choose **Add Project…** and select `$FIXTURES/QA Sample.xcodeproj`. Import and inspect only; do not grant build-script trust and do not build it. Select the project in the sidebar and inspect its details.

## Driving it with the native computer-use harness

Capture the import and selected project detail. Confirm the approved phone's identity as described in [device inventory](device-inventory.md), then select it from the listed devices. Compare the project's identity, sidebar selection, status and detail, and record the selected device. Quit only this clone, rerun `open -n "$APP_CLONE"`, then repeat doctor and bind to its unique identity. Before using **Refresh paired devices**, check that the selected device is still the same; a refresh can hide a persistence regression. After startup, select the imported project again and compare identity, status and detail once inspection settles. Sidebar selection is not expected to persist. Optionally refresh devices and inventory afterward as described in [device inventory](device-inventory.md). Use keyboard navigation to select the project and check that focus, selection and text remain readable. Record visible state before and after.

To reproduce inspection failure, temporarily replace only the copied project file, then use **Check for Updates**, capture the resulting **Unknown** and useful next step, and restore the file:

```sh
cp "$FIXTURES/QA Sample.xcodeproj/project.pbxproj" "$FIXTURES/project.pbxproj.backup"
printf 'invalid project\n' > "$FIXTURES/QA Sample.xcodeproj/project.pbxproj"
```

After the UI check, restore with `mv "$FIXTURES/project.pbxproj.backup" "$FIXTURES/QA Sample.xcodeproj/project.pbxproj"`. If checking a missing container separately, move only the copied `.xcodeproj` into a scratch archive and report whether its bookmark resolves the moved container; assert **Unknown** only when identity actually becomes unavailable. Restore the copy afterward. Never move the original project.

## Gotchas

The copied project must remain at its original scratch path through the restart check. If import, phone selection, inspection, or restart fails, report that prerequisite rather than asserting consistency. A missing project exercise changes only the scratch fixture.
