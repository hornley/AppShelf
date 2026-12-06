# Failure log context design

**Date:** 2026-12-05
**Status:** Approved by the user on 2026-12-05.
**Related evidence:** `operation-71DCA9CD-FAAF-47A6-980E-026F3033B68F.log`

## Problem

The attached inventory failure log identifies the operation and stage and keeps
the CoreDevice diagnostic, but leaves out context that would make similar
failures easier to distinguish and troubleshoot. In particular, a manual
installed-app refresh and post-install verification can both be recorded at
`verifyingInstallation`. The log does not identify the operation kind, selected
device name, or a safe summary of the command that failed, and it has no
timestamp or structured error category.

## Goal

Make local failure logs useful for diagnosing which operation failed, when it
failed, which device was targeted, and which fixed command family failed. Keep
the existing plain-language alert and local **Show Details** flow.

## Design

Add a structured failure context to the existing failure-log call sites. Each
failure log records:

- Operation ID and failure timestamp in ISO 8601 UTC.
- Operation kind. Existing log-producing paths use stable values such as
  `buildAndInstall`, `renewAndInstall`, `projectUpdateCheck`, `deviceDiscovery`,
  `installedAppsRefresh`, `recoveryRemoval`, and `recoveryVerification`. A
  post-install inventory failure retains its build or renewal kind and uses
  the verification stage.
- Existing operation stage and a stable error category.
- Device display name and exact device identifier when the failure targets a
  device.
- A safe, fixed command summary such as `xcrun devicectl device info apps`.
  Summaries contain only the executable and allowlisted subcommand names. They
  never include arguments, project paths, JSON output paths, or other values.
- Exit status when a process ran, followed by the existing bounded stdout and
  stderr tails after redaction.

The command summary and device fields are separate. The exact device
identifier is included in the device field for local debugging; command
summaries never contain arguments or identifier values. A missing field is
written as unavailable rather than inferred from stale device state.

Keep logs in `~/Library/Application Support/AppShelf/Logs/`. Do not add success
logs, a stage-by-stage timeline, log uploads, or changes to the user-facing
alert. The log remains failure-only and is opened through the existing **Show
Details** action.

## Redaction and privacy

Continue redacting credentials, private keys, provisioning-profile contents,
and other existing sensitive diagnostic blocks. Extend diagnostic redaction to
replace the user's home path and operation-specific project, build, and
temporary paths with a neutral marker before formatting command output. These
paths may be supplied to the redactor at runtime but are never serialized into
the log. Do not add project paths to the structured context or command
summaries.

Device names and exact device identifiers remain visible in the local log as
approved by the user for debugging. AppShelf does not transmit these logs or
device fields. Command summaries come from fixed labels in code, never from raw
command arguments.

## Error categorization

Use stable category names suitable for filtering and tests. Preserve existing
categories where they apply, including build, signing, install, launch,
identity, persistence, inventory, removal, and device failures. Categorize
inventory-query errors as inventory failures even when they originate from
the device-service command runner. Project update-check and device-discovery
failures receive explicit project-inspection and device-discovery categories.
Unknown errors use a general operation-failure category rather than guessing
from diagnostic text.

## Failure paths

Pass context explicitly at each existing log-writing boundary. This
distinguishes a user-requested inventory refresh from post-install verification
and from recovery verification, even when they use the same stage label.
Device-backed operations include the selected device's current display name
and identifier. Device discovery and other failures with no selected device
omit device fields. Where a process failure is available, provide its fixed
command summary and exit status; failures before process launch omit those
fields. This change adds context to current failure logs but does not expand
which failure paths create logs.

## Testing and acceptance

Fixture-based tests should verify that:

1. A failure log includes its timestamp, operation kind, stage, category,
   device name, exact device identifier, safe command summary, and exit status
   when supplied.
2. Each existing log-producing path identifies the correct operation kind;
   manual inventory refresh, post-install verification, and recovery
   verification remain distinguishable even when they share a stage.
3. Command summaries never contain argument values or local paths.
4. Home, project, build, and temporary paths in diagnostic output are redacted.
5. Existing credential, private-key, and provisioning-profile redaction still
   works, while ordinary CoreDevice failure guidance remains readable.
6. Missing device or process context is represented without falling back to
   stale device selection or inventing values.

Acceptance requires actionable local failure logs with those fields, no
command arguments or project paths in metadata, preserved sensitive-data
redaction, unchanged plain-language alerts, and no new device-side effect.

## Scope boundaries

This change does not change device discovery, retry failed device operations,
install or remove apps, alter network settings, change project sources or
bookmarks, or collect signing credentials, private keys, pairing secrets, or a
global Team ID. Device validation remains fixture-based; no physical-device
operation is needed to validate the logger.
