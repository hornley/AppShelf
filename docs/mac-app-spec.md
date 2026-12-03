# AppShelf Mac app — first usable milestone

Status: approved by the user in this session, 2026-12-03. User authorized the next Mac app milestone through Workflow. This document narrows the existing discovery PRD; it does not replace it.

## Outcome

A native SwiftUI Mac app remembers trusted local Xcode projects, selects a paired physical iPhone, builds and installs a selected project, launches it, and displays truthful signing expiry for installations it can associate with its own signed artifacts.

Use the current Mac/Xcode/iPhone baseline established in `../milestone-zero/validation.md`. Target this personal setup first; no broad compatibility claim.

## Included behavior

- Add an explicit `.xcodeproj` or `.xcworkspace` using a native file picker. Keep source files in place and persist their locations with bookmarks. Inspect runnable iOS app schemes and require a choice when ambiguous; explain when none are available. Remember scheme, configuration, and selected team when available. Explain that imported projects may execute build scripts.
- Show a persistent library with project name, selected scheme, selected-device installation observation, expiry state, and the most recent operation result. Handle removed/moved projects with a locate action.
- List Apple's paired devices and let the user explicitly choose one. Show device name and connection status before an operation. Display last-observed information when disconnected; do not imply it is live.
- Build with `xcodebuild`, using existing Xcode authentication and a separate DerivedData directory. Use Foundation Process argument arrays and structured JSON where Apple supports it. Never collect Apple passwords or private keys.
- Serialize build/install/launch operations. Show stages and useful failure diagnostics, including specific next steps for missing Xcode, locked/disconnected devices, signing failures, and build failures; keep the library responsive. Cancellation stops later stages and does not uninstall anything.
- Read bundle identity, signing profile dates, and earliest embedded-extension expiry from the resulting artifact. Install with `devicectl`, verify installed identity and successful launch, and retain installation provenance including device, artifact digest, expiry, and observation time.
- Offer Build & install, Open, and Renew & install. Renewal replaces in place; it never uninstalls first. Report unchanged expiry explicitly, as observed in the hardware experiment.
- Show exact expiry on inspection, hours/minutes below 24 hours, Expired after expiry, and Unknown where provenance is absent or unreliable. Update after restart and wake. Version/bundle matching alone does not prove an externally installed artifact is the tracked build; invalidate certainty when observed state conflicts, and disclose the last AppShelf installation as provenance rather than claiming detection of every external replacement.
- If the free-account installation limit is reached, preserve installed apps and explain the error. This milestone offers no automatic removal or slot swapping.
- Persist local state with atomic replacement in Application Support. Keep generated artifacts/logs local; provide failure log access without credentials or pairing secrets. Preserve source files when removing a library entry.

## Interface

Use native SwiftUI controls: one library window, device picker, Add project, project rows, project details for scheme/settings, and a compact activity area. Distinguish empty, loading, disconnected, unknown expiry, busy, and failed states. Disable conflicting operations while busy. Use the discovery concept as an interaction reference, not a requirement to reproduce its simulated slot counter or swap sheet.

## Deliberately deferred

Explicit slot swapping, snapshots and restore UI, interrupted-transfer recovery, automatic scheduled renewal, notifications, arbitrary IPA imports, app-owned signing credentials, public distribution, and dedicated security review remain outside this milestone. The ordinary sample restore experiment passed, but interruption recovery is still untested; do not expose a general backup guarantee.

USB isolation is deferred by explicit user direction. During actual Mac app testing, inspect documented transport capabilities and use USB only if this can be selected or established without disrupting the Mac's iPhone Personal Hotspot internet connection. A cable being present is insufficient evidence. Lack of USB-only proof does not block this milestone.

## Validation and acceptance

1. Build and launch the Mac app on this Mac. Add the disposable HardwareSample project, choose its scheme/device, restart AppShelf, and verify settings persist.
2. Run Build & install through the Mac UI on HardwareSample only. Confirm stage reporting, installed identity, launch, artifact provenance, and the actual profile expiry.
3. Renew the same sample in place. Verify its known file remains byte-for-byte identical and report whether the actual expiry changed. Do not remove other apps for this test; the sample already occupies its own slot.
4. Exercise invalid/missing project, build failure, unavailable device, and cancellation. Confirm actionable errors and no uninstall or later-stage installation after a failed/cancelled build. Use fixtures or injected command results where a physical disconnect would disrupt connectivity.
5. Verify countdown boundary/unknown states, extension minimum expiry, persisted state recovery, and safe process argument handling with focused behavior tests. Check native keyboard access and readable busy/error states.
6. Independently review specification compliance, code quality, and the integrated result. Record real checks and any hardware limits; do not mark unknown capabilities supported.

## Local workflow boundary

The repository currently has no commits or remote, and no project-specific GitHub/CI/deployment rules. Preserve all existing files; do not stage, commit, create a remote, publish, or deploy without the corresponding authorization. Specification and planning can be prepared locally. Resolve the intended GitHub repository before issue/PR actions; do not invent a destination. Initial delivery is a local Mac app tested on this machine, with no public deployment.
