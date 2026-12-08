# AppShelf Mac app — first usable milestone

Status: approved by the user on 2026-12-03 and amended on 2026-12-04 by the [installed-app inventory and error alerts spec](superpowers/specs/2026-12-04-installed-app-inventory-and-error-alerts-design.md), then amended on 2026-12-06 to automatically retry the pending operation once after confirmed removal. This document narrows the existing discovery PRD; it does not replace it.

## Outcome

A native SwiftUI Mac app remembers trusted local Xcode projects, selects a paired physical iPhone, builds and installs a selected project, launches it, and displays truthful signing expiry for installations it can associate with its own signed artifacts.

Use the current Mac/Xcode/iPhone baseline established in `../milestone-zero/validation.md`. Target this personal setup first; no broad compatibility claim.

## Included behavior

- Add an explicit `.xcodeproj` or `.xcworkspace` using a native file picker. Keep source files in place and persist their locations with bookmarks. Inspect runnable iOS app schemes and require a choice when ambiguous; explain when none are available. Remember scheme, configuration, and selected team when available. Explain that imported projects may execute build scripts.
- Show a persistent library with project name, selected scheme, selected-device installation observation, expiry state, and the most recent operation result. Handle removed/moved projects with a locate action.
- Re-inspect imported projects when the library opens and every 60 minutes while AppShelf is open. Provide **Check for Updates** in Project Details. Use the inspected bundle identifier for the selected scheme/configuration when deriving installed status. If that identity is missing, ambiguous, or unreadable, show Unknown with a useful next step and do not fall back to the cached identity. This read-only check does not build, install, remove apps, edit project sources or settings, or change AppShelf installation provenance.
- Persist the latest successful installed-app inventory locally for each paired iPhone, keyed by stable device identifier, with observation time and app identifiers plus available metadata. Let the user refresh the selected phone. Keep cached data visibly labeled as last observed/stale, and derive each project's installed status only from the selected phone's inventory. Keep this inventory separate from AppShelf installation provenance.
- Show every unique bundle identifier from the selected phone's inventory in **On this iPhone**, including apps whose bundle identifiers match managed projects. Selecting a managed app opens its matching project details; selecting an unmanaged app opens its installed-app details and **Open** action.
- List Apple's paired devices and let the user explicitly choose one. Show device name and connection status before an operation. Display last-observed information when disconnected; do not imply it is live.
- Build with `xcodebuild`, using existing Xcode authentication and a separate DerivedData directory. Use Foundation Process argument arrays and structured JSON where Apple supports it. Never collect Apple passwords or private keys.
- Serialize build/install/launch operations. Show stages and useful failure diagnostics, including specific next steps for missing Xcode, locked/disconnected devices, signing failures, and build failures; keep the library responsive. Cancellation stops later stages and does not uninstall anything.
- Present every user-facing failure in a plain-language AppShelf alert with a useful next step. Keep detailed redacted diagnostics in local logs and provide a Show Details path. Cancellation remains a distinct status rather than an error alert.
- Read bundle identity, signing profile dates, and earliest embedded-extension expiry from the resulting artifact. Install with `devicectl`, verify installed identity and successful launch, and retain installation provenance including device, artifact digest, expiry, and observation time.
- Offer Build & install, Open, and Renew & install. Renewal replaces in place; it never uninstalls first. Report unchanged expiry explicitly, as observed in the hardware experiment.
- Show exact expiry on inspection, hours/minutes below 24 hours, Expired after expiry, and Unknown where provenance is absent or unreliable. Update after restart and wake. Version/bundle matching alone does not prove an externally installed artifact is the tracked build; invalidate certainty when observed state conflicts, and disclose the last AppShelf installation as provenance rather than claiming detection of every external replacement.
- Only when Apple reports the free-account app limit during Build & Install or Renew & Install, refresh the operation's selected phone inventory and offer the refreshed list. The user may choose exactly one app, review a local-data deletion warning, and confirm. Immediately before removal, re-query the same phone and verify the selected app is still present; remove only that app, refresh to verify it is absent, then automatically resume the same pending operation once. Do not retry after any failure, cancellation, device change, or unverified removal; do not remove another app or offer cleanup for another error. A second free-account limit failure does not offer another cleanup. No real-device app installation/removal tests are authorized for this feature; use fixtures.
- Persist local state with atomic replacement in Application Support and migrate existing library data safely. Keep generated artifacts/logs and per-device inventory local; provide failure log access without credentials or pairing secrets. Preserve source files when removing a library entry.

## Interface

Use native SwiftUI controls: one library window, device picker, Installed Apps view with Refresh, Add project, project rows, project details for scheme/settings and **Check for Updates**, and a compact activity area. Distinguish empty, loading, disconnected, unknown expiry or project identity, busy, and failed states. Show current observations only within the existing 120-second freshness window; label older or failed observations as last observed. Disable conflicting operations while busy. Use the discovery concept as an interaction reference, not a requirement to reproduce its simulated slot counter or swap sheet.

## Deliberately deferred

Explicit slot swapping, snapshots and restore UI, interrupted-transfer recovery, automatic scheduled renewal, notifications, arbitrary IPA imports, app-owned signing credentials, public distribution, and dedicated security review remain outside this milestone. The ordinary sample restore experiment passed, but interruption recovery is still untested; do not expose a general backup guarantee.

USB isolation is deferred by explicit user direction. During actual Mac app testing, inspect documented transport capabilities and use USB only if this can be selected or established without disrupting the Mac's iPhone Personal Hotspot internet connection. A cable being present is insufficient evidence. Lack of USB-only proof does not block this milestone.

## Validation and acceptance

1. Build and launch the Mac app on this Mac. Add the disposable HardwareSample project, choose its scheme/device, restart AppShelf, and verify settings persist.
2. Run Build & install through the Mac UI on HardwareSample only. Confirm stage reporting, installed identity, launch, artifact provenance, and the actual profile expiry.
3. Renew the same sample in place. Verify its known file remains byte-for-byte identical and report whether the actual expiry changed. Do not remove other apps for this test; the sample already occupies its own slot.
4. Exercise invalid/missing project, build failure, unavailable device, and cancellation. Confirm actionable errors, no cleanup for non-limit failures or cancellation, and no later-stage installation after a failed/cancelled build. Use fixtures or injected command results where a physical disconnect would disrupt connectivity.
5. Verify countdown boundary/unknown states, extension minimum expiry, persisted state recovery, and safe process argument handling with focused behavior tests. Check native keyboard access and readable busy/error states.
6. Independently review specification compliance, code quality, and the integrated result. Record real checks and any hardware limits; do not mark unknown capabilities supported.
7. Use fixtures to verify per-device inventory persistence, current/stale/unknown project status, limit-error gating, explicit one-app selection and confirmation, the immediate pre-removal re-query, exact-app removal, post-removal verification, automatic one-time retry, and suppression of further cleanup after another limit error. Do not perform real-device installation or removal tests for this feature.

## Local workflow boundary

The public repository is hornley/AppShelf, with main as the default branch. AppShelf is a local Mac app; no CI workflows or deployment target are defined. Preserve untracked files. Do not stage, commit, push, create issues or pull requests, merge, publish, or deploy without a separate request. Specification and planning can be prepared locally.
