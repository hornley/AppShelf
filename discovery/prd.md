# AppShelf — living PRD

Status: proposed package for review, 2026-12-02. Personal use first. Working name unverified.

## Product and problem

A Mac app that remembers your local Xcode projects and helps you run them on a selected physical iPhone. It shows known signing expiry, rebuilds and installs on request, and helps rotate apps when the free-account installation limit is reached. Today this involves switching Xcode projects, manually checking installations, and remembering which builds expire.

Intended user: the owner of this Mac and iPhone, using a free Apple account already configured in Xcode. No multiuser service, remote server, payment, or account creation.

## Confirmed needs

- Select a connected iPhone using USB or an established Wi-Fi pairing.
- Keep a list of your own Xcode projects and know which apps are installed on the selected device.
- Build from those projects; install and launch with a primary action.
- Show time remaining until signing expires and offer renewal.
- Remove an app to make room for another, by explicit choice.
- Offer optional data backup and restore; remember the preference per app.
- Keep data local, rely on Xcode for Apple authentication, defer a separate security review until sharing.

## Journeys and acceptance criteria

### Add and run a project

Import a project/workspace, select a runnable iOS scheme when necessary, then choose Build & install.

Acceptance: project entry survives restart; ambiguous schemes require a choice; target device is visible before action; successful completion verifies installed identity and launch. Missing project, missing Xcode, locked/disconnected phone, signing failure, and build failure each give a specific next step and retain diagnostics. Build failure never removes an installed app.

### See and renew expiry

Each installed tracked build shows a duration and exact expiry on inspection. Under 24 hours shows hours/minutes, expired shows Expired. Unknown expiry is a first-class state, never a guessed seven-day clock.

Acceptance: use actual profile expiry, including the earliest relevant embedded-extension expiry. Record artifact identity, expiry, device identity, and successful installation time. Display last-observed status when offline. Builds installed outside AppShelf have unknown expiry unless reliably matched; matching bundle/version alone is insufficient proof. Renew & install rebuilds and replaces the same app in place, never uninstalls it first. Read the resulting expiry; if unchanged, explain that signing was not extended. Countdown updates after sleep/wake and app restart. No background automatic renewal or notification permission is required in v1.

### Switch apps when space is needed

Build and validate the incoming artifact first. When a free-account slot must be freed, show installed eligible developer apps and require an explicit outgoing selection. Never remove an unrelated App Store app. Device listings may not prove which apps count against this team's quota; installation errors remain authoritative.

Acceptance: if no slot is needed, do not ask to remove an app. Removal names the app and device, states data consequences, and uses the remembered backup preference visibly. App ID registration failures do not trigger more removals. If install fails after removal, preserve the outgoing artifact/snapshot, report the exact stage, and offer explicit recovery; do not promise automatic rollback.

### Optional save and restore

Choices: Save app data before removal, or Remove without saving. Remember the choice per project and show it each time. Default is unselected until first choice. Restore only the same app identity on the original device in v1.

Acceptance: backup is offered only after the device/tool combination passes validation. Record timestamp, app identity, captured domains, and snapshot status. Stop the app before snapshot where supported; refuse an inconsistent snapshot. If selected backup fails, removal stops. User can cancel or separately choose removal without saving. Unsupported backup never silently falls back to deletion. Preserve the previous complete snapshot until the new one completes. Offer restore before first launch; failed restore retains the snapshot and provides retry. Explain that saved files do not guarantee keychain, cloud, or all shared data. If backup cannot be made reliable on this device, show that clearly and return the scope decision to the user rather than declaring the full feature complete.

### Manage stored data

Acceptance: user can inspect snapshot date/size, reveal its local location, and explicitly delete it. Removing a project from the list does not delete source files or silently delete snapshots. Keep the latest completed snapshot per app/device; replacing it states that the older snapshot will be discarded after successful completion.

## Experience

One library view, selected-device picker, installed count, and app rows. Row status distinguishes installed, not installed, expired, unknown expiry, and busy. Primary actions: Open, Build & install, Renew & install. Removal and project details are secondary. A swap sheet asks which app to remove and whether to save its data. A concise activity area shows build, save, remove, install, restore, and launch stages; detailed logs are available on failure. Empty library offers Add project; missing device offers reconnect/pairing guidance; loading disables destructive actions. Exploratory visual: concept.html.

## Alternatives and scope

AltStore activation and Sideloadly renewal are close analogues; Xcode already performs manual deployment. The chosen focus is local source projects and known installed-build expiry. See research.md for sourced comparison.

Excluded/deferred: arbitrary IPA catalog, downloading binaries from the phone, Apple credential collection, bypassing Apple limits, App Store/enterprise management, private framework linking, internet device access, automatic scheduled builds, multiple-device batch actions, complete-device backups, guaranteed full-state restore, commercial distribution, and telemetry.

## Success and dependencies

Success means the user can add their real projects once, run a selected app without opening its Xcode UI, see truthful expiry, renew in place without losing a test file, and switch a fourth app into a full device through an explicit removal. If save-data is enabled, its tested round-trip must restore the agreed sample state. No invented adoption or performance targets.

Requires Xcode, configured signing/team, trusted device with Developer Mode, compatible SDK/device OS, and buildable projects. Builds may execute project scripts; only import trusted projects. Signing and uncached dependency resolution may require internet even though the app has no cloud service. Weekly App ID registration limits remain outside app control.

## Risks and remaining decisions

Hardware validation is still required: exact OS/Xcode baseline, renewal behavior, Wi-Fi reliability, and backup coverage. Native SwiftUI and manual project import are recommendations awaiting review. Name is temporary. Implementation location will be established if the user asks to build. Core success does not depend on commercial packaging or a public release.
