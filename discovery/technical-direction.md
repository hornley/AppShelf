# Proposed technical direction

Draft for review. Priorities established through discovery: personal maintained tool, macOS only, real iPhone, local Xcode source projects, free-account renewal, optional data preservation. Security scope confirmed: baseline protections now, dedicated review deferred until sharing.

## Recommendation and alternatives

**Swift + SwiftUI macOS app, launching Apple's command-line tools.** Best fit for a small native utility with file picking and device progress. Use Foundation Process with an argument array and explicit working directory; never interpolate project names into shell commands. Use system profile-decoding facilities or the system security tool to read signed profile contents. Do not link private CoreDevice APIs. No third-party runtime is necessary initially.

**Script or Shortcuts launcher:** fastest proof, adequate for the first hardware experiment; poor persistent expiry and backup interaction. **Tauri/Electron:** useful with an existing web UI/team or cross-platform requirement; neither is present, so an additional runtime/bridge is unnecessary. Revisit only if those requirements change.

This is a recommendation, not a verified build configuration. Target this user's installed compatible macOS/Xcode/iOS versions first; record the versions during milestone zero rather than asserting a broad minimum.

## State and storage

Store project bookmarks, selected scheme/configuration/team, bundle identity, backup preference, and last activity in a small versioned local JSON file with atomic replacement. Keep source projects in place. Use Application Support for generated artifacts, install records, and app/device-specific snapshots; private filesystem permissions, no uploads. Retain the last usable outgoing artifact when a swap may need recovery. Snapshot manifests list captured domains and completion status. Delete old artifacts only when no current install/snapshot/recovery record needs them.

Track separately: Project, BuildArtifact (hash, signing identity, expiry and extension expiries), DeviceObservation (identity, apps, observation time), InstallRecord (device + artifact + observed outcome), Snapshot (app + device + domains + completion). An observed app record is not proof of a particular signing profile. Out-of-band installation can make local history stale; show provenance and unknown state instead of inferring exact expiry from version numbers.

## Operations and data flow

Project selection → inspect schemes/settings → xcodebuild for selected physical device → read product identity/profile/expiry → verify target device → optional explicit slot removal → devicectl install → optional restore → launch → save install record.

Use xcrun to locate the selected Xcode's tools. xcodebuild uses existing Xcode authentication and automatic signing, with provisioning updates when needed. Supply a separate DerivedData directory per project configuration to avoid mutating unrelated build output. Capture structured device JSON to private temporary files; inspect command capabilities before relying on fields. Device discovery is Apple's paired-device list. No app-owned LAN listener or custom pairing protocol.

Serialize mutations in one operation queue for v1. States: preparing/building, awaiting removal choice, backing up, removing, installing, restoring, launching, succeeded/failed/cancelled. Recheck device and app identity before a destructive stage. A restart reconciles actual installed state; it never blindly repeats uninstall. Disconnect or cancellation stops further stages, and preserves completed snapshots and usable builds. A failed backup cannot transition to removal without a new explicit destructive choice. Rebuilding does not count as renewal until the resulting profile expiry is checked.

## Baseline protection and retention

No new authentication layer: one local OS user, Xcode-managed Apple credentials. Never read, store, log, or export Apple passwords, private signing keys, or pairing secrets. Device access still permits app installation/deletion; always show selected device and app. Imported projects can execute build scripts, so do not auto-discover/build untrusted folders. Redact secrets and profile/device identifiers from shareable logs. Saved app files may be sensitive; mark them as local snapshots, provide explicit deletion, and use OS file permissions. No custom encryption or claim of protection from a compromised OS account. Local backups may be included in the user's Mac backup system; state that in storage details.

Private local use has no subscription or hosted operating cost. Existing Mac/iPhone storage and build resources are required. Internet may still be required by Apple signing or project dependencies. Initial delivery is a locally built Mac app, outside the Mac App Store. Sandboxing/notarization/public distribution need separate validation if sharing is requested.

## First implementation milestone (after package review)

Start with a disposable sample app and explicit device selection. Record tool/OS versions and compatibility. Demonstrate list → build → install → launch; put a known file in the app; repeat in place and verify it remains. Inspect actual signing dates before/after renewal. Repeat device operations over an existing Wi-Fi pairing. Then validate optional snapshot → remove → reinstall → restore, including failure and disconnect cases. Never use valuable app data as the first test.

Results gate the promised backup coverage. If unsupported, the user decides whether a clear no-backup switcher is still useful. Follow with the smallest native library view, then explicit full-slot swapping. No blanket automated backup guarantee.

## Product versus development coordination

The product runs local build/device commands; it has no AI agents, backend jobs, or hosted orchestration. Development proceeds through hardware validation, library/expiry, then swapping/optional snapshots. No parallel implementation team or model choice is assumed. No implementation has started. After review and an explicit build request, reuse these artifacts through the installed workflow skill and establish the intended project directory and its rules.
