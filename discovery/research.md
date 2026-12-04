# Similar-project research

As of 2026-12-02. Recommendation: a project library with expiry tracking, rebuild/install, and explicit slot swapping fits this user's personal workflow. General IPA installation and renewal already have established alternatives. This is a workflow recommendation, not evidence of novelty or demand.

## Closest alternatives

- **AltStore Classic / AltServer:** active/inactive apps, signing refresh, deactivate with data backup, and reactivate with restore. Borrow explicit activation choices and stored snapshots. It is centered on IPAs rather than building local Xcode projects. Its backup claims do not establish complete restoration for our implementation. [Activation guide](https://faq.altstore.io/altstore-classic/activating-apps), [source and license](https://github.com/altstoreio/AltStore).
- **Sideloadly:** desktop IPA installation and automatic renewal over USB or Wi-Fi. Its FAQ describes overwriting with matching identity to retain data. Useful alternative if the input is an existing IPA rather than source code. Borrow visible renewal state; avoid expanding into account/signing infrastructure. [Official FAQ](https://sideloadly.io/faq.html).
- **SideStore:** on-phone signing refresh after computer setup. Its pairing/VPN/signing dependencies solve a different need from a Mac that already has Xcode. No need to reproduce this architecture. [Project](https://github.com/SideStore/SideStore), [documentation](https://docs.sidestore.io/).
- **Xcode device management:** lists, installs, and removes development apps; the CLI provides device operations. This is the foundation and the simplest existing manual alternative. A remembered project library and an accurate signing countdown are the proposed convenience. UI availability depends on Xcode version. [Managing apps](https://developer.apple.com/documentation/xcode/managing-apps-on-devices), [command-line device tools](https://developer.apple.com/documentation/xcode/interacting-with-devices-using-the-command-line).

## Useful adjacent projects

- **iOS App Signer:** signing GUI for existing artifacts, rather than source-project lifecycle management. [Repository](https://github.com/DanTheMan827/ios-app-signer).
- **ios-deploy:** its README directs modern iOS development toward Apple's tools; avoid choosing this as a new device engine. [Repository](https://github.com/ios-control/ios-deploy).
- **pymobiledevice3:** broad device-protocol tooling, including whole-device backup. More dependency and protocol surface than this app needs. Its GPL license requires attention before code reuse/distribution. [Repository](https://github.com/doronz88/pymobiledevice3).
- **LiveContainer:** hosts apps inside one installed container. Its limitations around entitlements, extensions, and isolation make it unsuitable for testing normal standalone development installs. [Repository and limitations](https://github.com/LiveContainer/LiveContainer).

## Decision-critical constraints

Apple states Personal Team limits of three installed apps per device, ten App IDs, three registered devices, and seven-day provisioning. Removing an app frees an installation slot, not an App ID registration or signing expiry. Extensions can consume additional App IDs. Do not display a fabricated remaining-registration quota. [Apple account overview](https://developer.apple.com/help/account/basics/about-your-developer-account/), [AltStore App IDs](https://faq.altstore.io/altstore-classic/app-ids).

Use local signed artifacts or rebuild from the project. Apple's documented CLI installs app bundles and accesses specific data-container domains; it does not document exporting an installed app into a reusable installer. Use paired devices, not arbitrary LAN scanning. [Apple CLI guide](https://developer.apple.com/documentation/xcode/interacting-with-devices-using-the-command-line).

The countdown must use the signed build's actual provisioning expiry, not install time plus seven days. Provisioning profiles contain validity information. Associate that artifact with a successful device installation. A local build alone does not prove what is installed. [Apple TN3125](https://developer.apple.com/documentation/technotes/tn3125-inside-code-signing-provisioning-profiles).

Container copies are not whole-app backups. Uninstall deletes app data; keychain retention is not a guaranteed contract. Avoid promising complete restoration or silently removing an app after a failed backup. [Apple removal semantics](https://developer.apple.com/documentation/devicemanagement/remove-application-command), [Apple DTS on keychain persistence](https://developer.apple.com/forums/thread/36442), [container copy domains](https://developer.apple.com/documentation/xcode/interacting-with-devices-using-the-command-line).

## Options and interpretation

1. **Project library plus deliberate swaps — recommended.** Best match for confirmed requirements. Make backup conditional on validation, not a prerequisite for apps whose data is disposable.
2. **General IPA sideloader.** More overlap with AltStore/Sideloadly and unnecessary credential/signing scope for this user.
3. **Keep using Xcode or scripts.** Lowest build effort, but does not provide the desired unified countdown and app switching experience.

## Evidence limits and next validation

The source worker reported read-only local observations of Xcode tooling and developer-app records, but no backup, installation, removal, or renewal round-trip was performed. Do not treat those observations as a supported OS matrix. Some current Apple documentation describes newer device-management UI than the installed Xcode. Exact Xcode/macOS/iOS versions must be recorded during the first validation.

Verify in-place renewal preserves a known file; compare old and new actual expiry rather than assuming rebuilding always renews it. Then validate backup/remove/reinstall/restore on disposable data, including a failed backup and a disconnected phone. Test USB first and paired Wi-Fi next. Public project search found no exact match for this combination, which does not establish absence of competitors. Release numbers and broad compatibility claims are deliberately not used to choose the architecture.
