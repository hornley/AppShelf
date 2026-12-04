# AppShelf — discovery package

Draft for review, 2026-12-02. Personal macOS tool for managing your own Xcode projects on your iPhone. Working name only; name, trademark, and domain availability have not been checked. Alternatives: BuildShelf, PocketBuild.

- [Research](research.md): similar projects, sources, limitations.
- [Product requirements](prd.md): agreed needs, proposed behavior, acceptance criteria.
- [Technical direction](technical-direction.md): recommendation, risks, first milestone.
- [Exploratory screen](concept.html): simulated interactions; no connection to a device.

Decisions confirmed: personal use first; free Apple account; build from local Xcode projects; expiry countdown; optional data backup remembered per app; local storage; Xcode handles Apple sign-in; separate security review deferred until sharing.

Proposed for review: native SwiftUI app, manual renewal, explicit project import, supported-device validation before backup is enabled. No repository, product implementation, deployment, or device mutation is part of this discovery package.
