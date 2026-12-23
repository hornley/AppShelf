# Paired device and inventory

## Sub-features

Read-only paired-device selection, connection observation, inventory refresh, deduplicated count and inventory freshness.

## How to get to it (user POV)

Open the isolated clone, confirm the approved phone identity using `xcrun devicectl list devices` without saving its identifiers, then choose it in **Paired iPhone**. Select the circular **Refresh paired devices** control and the **Refresh installed apps for the selected iPhone** control.

## Driving it with the native computer-use harness

Capture the device selection and refresh result. Compare the displayed installed-app count with the number of distinct bundle IDs in the selected device's isolated `installedAppsByDeviceID` snapshot, without exporting identifiers or names. The visible count must reflect deduplication. Check the inventory's **Current**, **Last observed**, or **Last observed · stale** label against the actual observation and refresh result. Independently check the connection's last-observed state and time against the naturally reported device state; an old disconnected observation is not proof of a current disconnection. Record state, time and count only. Select an installed-app row without opening the app, and compare its selection and detail.

## Gotchas

Do not manipulate connectivity or pairing to manufacture disconnected or stale states. If discovery, inventory or approved identity is unavailable, record the limitation and do not claim that state was verified. The selected device and inventory are written only to the fresh QA home; do not expose unrelated app names in screenshots.
