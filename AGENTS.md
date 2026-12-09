# AppShelf project guidance

AppShelf is a local SwiftUI Mac utility for managing trusted Xcode projects and installing their iOS apps to an explicitly selected paired iPhone. See [the approved Mac app specification](docs/mac-app-spec.md), [implementation plan](docs/superpowers/plans/2026-12-03-mac-app.md), [usage guide](docs/mac-app-usage.md), and [validation record](docs/mac-app-validation.md).

## Project map and commands

- `AppShelf/Domain` holds persisted models and service contracts.
- `AppShelf/Projects`, `Devices`, `Signing`, and `Operations` own project access, paired-device discovery, signing metadata, and build/install work.
- `AppShelf/Views` and the app root compose the SwiftUI interface.
- `AppShelfTests` contains behavior-focused XCTest coverage using fixtures.
- Build and test from the repository root with:

  ```sh
  xcodebuild -project AppShelf.xcodeproj -scheme AppShelf -destination 'platform=macOS' -derivedDataPath /tmp/AppShelf-MacApp/DerivedData build
  xcodebuild -project AppShelf.xcodeproj -scheme AppShelf -destination 'platform=macOS' -derivedDataPath /tmp/AppShelf-MacApp/DerivedData test
  ```

The project targets macOS 26.0 and uses Swift 6, SwiftUI, Foundation, and XCTest without third-party dependencies.

## Safety and workflow boundaries

- Preserve the existing discovery files and hardware-validation sample. Hardware operations are limited to `milestone-zero/HardwareSample.xcodeproj` on the approved paired iPhone, after reconfirming its identity and state. Never install or remove another app or alter hotspot/network settings; USB-only proof remains deferred.
- Do not collect or hardcode signing credentials, private keys, pairing secrets, or a global Team ID. Xcode manages signing credentials.
- Imported projects require explicit trust because Xcode build scripts can run. A failure or cancellation must not continue to installation.
- The public GitHub repository is `hornley/AppShelf`, with `main` as the default branch. The no-new-code-comments workflow is the only defined CI workflow; no deployment target is defined. Preserve untracked user files. Do not stage, commit, push, create issues/PRs, merge, or deploy without a new explicit request.
- Follow the approved plan and the `workflow-implementation` skill for implementation. Keep code changes delegated to the assigned implementation worker; route fixes through a bounded delegated task. Run the plan's checks on the integrated result.
- Do not write code comments or docstrings in source code, tests, scripts, configuration, or generated code. This includes inline, block, documentation, TODO, and FIXME comments.

## No-new-comments gate

- From the repository root, create and activate a temporary Python 3.12 virtual environment with `python3.12 -m venv /tmp/appshelf-comment-gate-venv` and `source /tmp/appshelf-comment-gate-venv/bin/activate`. Confirm `python --version` reports Python 3.12, then run `python -m pip install -r scripts/requirements-comment-gate.txt`, `python scripts/prove_no_new_code_comments.py`, and `python scripts/check_no_new_code_comments.py`; the gate uses `BASE_REF` when set and otherwise compares against `origin/main`.
- The CI workflow and local comment-gate instructions use Python 3.12.
- The checker records SHA-256 fingerprints for the four pre-existing untracked `.agents/skills/verify-appshelf/` files in `LOCAL_UNTRACKED_BASELINE`. It ignores only those exact unchanged contents; changed or newly added untracked files remain checked. Python bytecode under `scripts/__pycache__/` is generated cache, not source, and is skipped.
- The GitHub Actions job is `no-new-code-comments`; it runs the same proof and gate commands for every pull request and push to `main`, compares against the PR base SHA or previous push SHA, and fetches full history.
- Current local candidate result on 2026-12-09: passed. Authenticated GitHub checks confirmed `hornley/AppShelf` is user-owned, has no repository rulesets, and has an unprotected `main` branch; therefore, `no-new-code-comments` is not enforced as a required check.
