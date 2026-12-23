# Operation cancellation and diagnostics

## Sub-features

Cancellation stops subsequent operation stages; errors retain useful, redacted diagnostic context.

## How to get to it (user POV)

Build and install and **Show Details** are user-facing paths, but live phone app operations are outside this verification's authorization. Exercise their fixture-backed boundaries instead.

## Driving it with the native computer-use harness

Do not trigger a real build, installation, app launch or removal. From the repository root run the fixture suites and save their result:

```sh
set -o pipefail
xcodebuild -project AppShelf.xcodeproj -scheme AppShelf -destination 'platform=macOS' -derivedDataPath /tmp/AppShelf-MacApp/IntegratedData -only-testing:AppShelfTests/BuildCoordinatorTests -only-testing:AppShelfTests/FailureLogStoreTests -only-testing:AppShelfTests/ProjectUpdateCheckTests -only-testing:AppShelfTests/InstalledAppsViewTests test | tee "$EVIDENCE/fixture-tests.txt"
```

Inspect results for cancellation preventing later stages and for diagnostic context and redaction. Record failures explicitly. These tests use fixtures; they do not prove the real phone operation or the visible alert and Show Details journey.

## Gotchas

The fixture tests cannot establish hardware behavior or replace a GUI journey. No real-device app build, installation, launch, removal, or network or pairing change is authorized here.
