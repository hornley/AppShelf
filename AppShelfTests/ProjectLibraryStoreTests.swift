import XCTest
@testable import AppShelf

final class ProjectLibraryStoreTests: XCTestCase {
    func testOperationResultDecodesWithoutOptionalProjectID() throws {
        let data = Data(#"{"operationID":"00000000-0000-0000-0000-000000000001","stage":"failed","message":"Old record","completedAt":"2026-12-06T00:00:00Z","failureLogPath":null}"#.utf8)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let result = try decoder.decode(OperationResult.self, from: data)
        XCTAssertEqual(result.message, "Old record")
        XCTAssertNil(result.projectID)
    }

    func testProjectPackageValidationAcceptsOnlyMarkedXcodePackageDirectories() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let project = directory.appendingPathComponent("Sample.xcodeproj", isDirectory: true)
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        try Data().write(to: project.appendingPathComponent("project.pbxproj"))

        let workspace = directory.appendingPathComponent("Sample.xcworkspace", isDirectory: true)
        try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true)
        try Data().write(to: workspace.appendingPathComponent("contents.xcworkspacedata"))

        let arbitraryDirectory = directory.appendingPathComponent("Other.xcodeproj", isDirectory: true)
        try FileManager.default.createDirectory(at: arbitraryDirectory, withIntermediateDirectories: true)
        let directoryMarker = directory.appendingPathComponent("DirectoryMarker.xcodeproj", isDirectory: true)
        try FileManager.default.createDirectory(at: directoryMarker.appendingPathComponent("project.pbxproj"), withIntermediateDirectories: true)
        let arbitraryFile = directory.appendingPathComponent("Other.xcworkspace")
        try Data().write(to: arbitraryFile)

        XCTAssertTrue(ProjectBookmarkAccess.isValidProjectPackage(project))
        XCTAssertTrue(ProjectBookmarkAccess.isValidProjectPackage(workspace))
        XCTAssertFalse(ProjectBookmarkAccess.isValidProjectPackage(arbitraryDirectory))
        XCTAssertFalse(ProjectBookmarkAccess.isValidProjectPackage(directoryMarker))
        XCTAssertFalse(ProjectBookmarkAccess.isValidProjectPackage(arbitraryFile))
        XCTAssertFalse(ProjectBookmarkAccess.isValidProjectPackage(directory))
    }

    func testRoundTripsLibraryAcrossStoreInstances() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("library.json")
        let store = ProjectLibraryStore(fileURL: file)
        let entry = TrustedProject(name: "A", kind: .xcodeProject,
                                   bookmark: ProjectBookmark(data: Data([1]), displayPath: "/tmp/A.xcodeproj", isStale: false),
                                   buildSettings: ProjectBuildSettings(scheme: "A", configuration: "Debug", developmentTeam: nil),
                                   trustedForBuildScripts: true)
        let snapshot = LibrarySnapshot(projects: [entry])
        try await store.save(snapshot)
        let loaded = try await ProjectLibraryStore(fileURL: file).load()
        XCTAssertEqual(loaded.projects.count, 1)
        XCTAssertEqual(loaded.projects[0].name, entry.name)
        XCTAssertEqual(loaded.projects[0].bookmark.displayPath, entry.bookmark.displayPath)
        XCTAssertEqual(loaded.projects[0].bookmark.data, entry.bookmark.data)
        XCTAssertEqual(loaded.projects[0].buildSettings.scheme, entry.buildSettings.scheme)
        XCTAssertEqual(loaded.projects[0].trustedForBuildScripts, true)
    }

    func testInstalledInventoryPersistsPerDeviceAcrossReloads() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("library.json")
        let store = ProjectLibraryStore(fileURL: file)
        let observedAt = Date(timeIntervalSince1970: 1_800_000_000)
        try await store.recordInstalledApps(deviceID: "synthetic-device-a",
                                            apps: [DeviceApp(bundleID: "org.example.alpha", displayName: "Alpha",
                                                             version: "2.4", metadata: ["category": "utility"])],
                                            observedAt: observedAt)
        try await store.recordInstalledApps(deviceID: "synthetic-device-b", apps: [DeviceApp(bundleID: "org.example.beta")],
                                            observedAt: observedAt)

        let reloaded = try await ProjectLibraryStore(fileURL: file).load()
        XCTAssertEqual(reloaded.installedAppsByDeviceID["synthetic-device-a"]?.observedAt, observedAt)
        XCTAssertEqual(reloaded.installedAppsByDeviceID["synthetic-device-a"]?.apps,
                       [InstalledApp(bundleID: "org.example.alpha", displayName: "Alpha", version: "2.4",
                                     metadata: ["category": "utility"])])
        XCTAssertEqual(reloaded.installedAppsByDeviceID["synthetic-device-b"]?.apps.map(\.bundleID), ["org.example.beta"])
        let serialized = try String(contentsOf: file, encoding: .utf8)
        XCTAssertFalse(serialized.contains("deviceName"))
    }

    func testVersionOneMigrationPreservesExistingLibraryState() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("library.json")
        let bookmark = ProjectBookmark(data: Data([4, 5]), displayPath: "/fixture/Trusted.xcodeproj", isStale: false)
        let provenance = InstallationProvenance(deviceID: "synthetic-device", bundleID: "org.example.app",
                                                artifactSHA256: "fixture-hash", embeddedProfileExpiry: nil,
                                                installedAt: Date(timeIntervalSince1970: 100),
                                                lastObservedAt: Date(timeIntervalSince1970: 200))
        let project = TrustedProject(name: "Trusted", kind: .xcodeProject, bookmark: bookmark,
                                     buildSettings: ProjectBuildSettings(scheme: "Fixture", configuration: "Debug", developmentTeam: nil),
                                     trustedForBuildScripts: true, lastInstallation: provenance)
        let device = DeviceSelection(id: "synthetic-device", name: "Fixture Phone", platform: "iOS",
                                     pairingState: "paired", lastObservation: nil)
        let operation = OperationResult(operationID: UUID(), stage: .completed, message: "Fixture complete",
                                        completedAt: Date(timeIntervalSince1970: 300), failureLogPath: nil)
        let versionOne = LibrarySnapshot(schemaVersion: 1, projects: [project], selectedDevice: device,
                                         lastOperation: operation)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: encoder.encode(versionOne)) as? [String: Any])
        object.removeValue(forKey: "installedAppsByDeviceID")
        try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]).write(to: file)

        let migrated = try await ProjectLibraryStore(fileURL: file).load()
        XCTAssertEqual(migrated.schemaVersion, LibrarySnapshot.currentSchemaVersion)
        XCTAssertEqual(migrated.projects.first?.bookmark.displayPath, bookmark.displayPath)
        XCTAssertEqual(migrated.projects.first?.bookmark.data, bookmark.data)
        XCTAssertEqual(migrated.projects.first?.lastInstallation?.artifactSHA256, "fixture-hash")
        XCTAssertTrue(migrated.projects.first?.trustedForBuildScripts == true)
        XCTAssertEqual(migrated.selectedDevice?.id, "synthetic-device")
        XCTAssertEqual(migrated.lastOperation?.message, "Fixture complete")
        XCTAssertTrue(migrated.installedAppsByDeviceID.isEmpty)
        let migratedObject = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        XCTAssertEqual(migratedObject["schemaVersion"] as? Int, LibrarySnapshot.currentSchemaVersion)
        XCTAssertNotNil(migratedObject["installedAppsByDeviceID"] as? [String: Any])
    }

    func testFailedInventoryQueryLeavesLastSuccessfulSnapshotUntouched() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("library.json")
        let store = ProjectLibraryStore(fileURL: file)
        let originalTime = Date(timeIntervalSince1970: 1_700_000_000)
        try await store.recordInstalledApps(deviceID: "synthetic-device", apps: [DeviceApp(bundleID: "org.example.cached")],
                                            observedAt: originalTime)

        let service = FailedInventoryQueryFixture()
        do {
            let apps = try await service.listApps(deviceID: "synthetic-device")
            try await store.recordInstalledApps(deviceID: "synthetic-device", apps: apps, observedAt: Date())
            XCTFail("Expected the fixture query to fail")
        } catch is InventoryFixtureError {
            // Failed queries do not call the success-only persistence API.
        }
        let afterFailure = try await ProjectLibraryStore(fileURL: file).load()
        XCTAssertEqual(afterFailure.installedAppsByDeviceID["synthetic-device"]?.observedAt, originalTime)
        XCTAssertEqual(afterFailure.installedAppsByDeviceID["synthetic-device"]?.apps.map(\.bundleID), ["org.example.cached"])
    }

    func testInventoryWriteFailurePreservesLastSuccessfulSnapshot() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
            try? FileManager.default.removeItem(at: directory)
        }
        let file = directory.appendingPathComponent("library.json")
        let store = ProjectLibraryStore(fileURL: file)
        let originalTime = Date(timeIntervalSince1970: 1_700_000_000)
        try await store.recordInstalledApps(deviceID: "synthetic-device", apps: [DeviceApp(bundleID: "org.example.original")],
                                            observedAt: originalTime)

        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: directory.path)
        do {
            try await store.recordInstalledApps(deviceID: "synthetic-device", apps: [DeviceApp(bundleID: "org.example.replacement")],
                                                observedAt: originalTime.addingTimeInterval(10))
            XCTFail("Expected the atomic library write to fail")
        } catch {
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        }

        let persisted = try await ProjectLibraryStore(fileURL: file).load()
        XCTAssertEqual(persisted.installedAppsByDeviceID["synthetic-device"]?.observedAt, originalTime)
        XCTAssertEqual(persisted.installedAppsByDeviceID["synthetic-device"]?.apps.map(\.bundleID), ["org.example.original"])
    }

    func testInstalledAppsCurrentStaleAndUnknownPolicy() {
        let now = Date(timeIntervalSince1970: 2_000)
        let current = InstalledAppsSnapshot(observedAt: now.addingTimeInterval(-119), apps: [])
        let stale = InstalledAppsSnapshot(observedAt: now.addingTimeInterval(-120), apps: [])
        let future = InstalledAppsSnapshot(observedAt: now.addingTimeInterval(1), apps: [])
        XCTAssertEqual(InstalledAppsPolicy.freshness(of: current, now: now), .current)
        XCTAssertEqual(InstalledAppsPolicy.freshness(of: stale, now: now), .stale)
        XCTAssertEqual(InstalledAppsPolicy.freshness(of: nil, now: now), .unknown)
        XCTAssertEqual(InstalledAppsPolicy.freshness(of: future, now: now), .unknown)
    }

    func testMalformedAndUnsupportedFilesArePreserved() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("library.json")
        let store = ProjectLibraryStore(fileURL: file)
        let malformed = Data("{broken".utf8)
        let future = try JSONSerialization.data(withJSONObject: ["schemaVersion": 999, "projects": [], "selectedDevice": NSNull(), "lastOperation": NSNull()])
        for bytes in [malformed, future] {
            try bytes.write(to: file)
            do { _ = try await store.load(); XCTFail("Expected unreadable library") }
            catch { XCTAssertEqual(try Data(contentsOf: file), bytes) }
        }
    }

    func testFailedLibraryLoadBlocksWritesAndPreservesFile() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("library.json")
        let original = Data("{broken".utf8)
        try original.write(to: file)
        let model = await MainActor.run {
            ProjectLibraryViewModel(store: ProjectLibraryStore(fileURL: file), inspector: StaticProjectInspector())
        }
        await model.load()
        await model.addProject(at: directory.appendingPathComponent("New.xcodeproj"))
        XCTAssertTrue(try Data(contentsOf: file).elementsEqual(original))
        let message = await MainActor.run { model.message }
        XCTAssertTrue(message?.contains("blocked changes") == true)
    }

    func testProjectMutationPreservesConcurrentDeviceOperationAndProvenance() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let projectURL = directory.appendingPathComponent("Shared.xcodeproj", isDirectory: true)
        try FileManager.default.createDirectory(at: projectURL, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let project = TrustedProject(name: "Shared", kind: .xcodeProject,
                                     bookmark: try ProjectBookmarkAccess.bookmark(for: projectURL),
                                     buildSettings: ProjectBuildSettings(scheme: "App", configuration: "Debug", developmentTeam: nil))
        let file = directory.appendingPathComponent("library.json")
        let store = ProjectLibraryStore(fileURL: file)
        try await store.save(LibrarySnapshot(projects: [project]))
        let model = await MainActor.run { ProjectLibraryViewModel(store: store, inspector: StaticProjectInspector()) }
        await model.load()

        var latest = try await store.load()
        let device = DeviceSelection(id: "device-1", name: "Phone", platform: "iOS", pairingState: "paired", lastObservation: nil)
        let provenance = InstallationProvenance(deviceID: device.id, bundleID: "com.example.app", artifactSHA256: "abc",
                                                embeddedProfileExpiry: nil, installedAt: .now, lastObservedAt: .now)
        latest.selectedDevice = device
        latest.lastOperation = OperationResult(operationID: UUID(), stage: .completed, message: "Installed", completedAt: .now, failureLogPath: nil)
        latest.projects[0].lastInstallation = provenance
        try await store.save(latest)

        var edited = project
        edited.trustedForBuildScripts = true
        await model.update(edited)
        let persisted = try await store.load()
        XCTAssertEqual(persisted.selectedDevice?.id, device.id)
        XCTAssertEqual(persisted.lastOperation?.message, "Installed")
        XCTAssertEqual(persisted.projects[0].lastInstallation?.artifactSHA256, "abc")
        XCTAssertTrue(persisted.projects[0].trustedForBuildScripts)

        let newDevice = DeviceSelection(id: "device-2", name: "Other Phone", platform: "iOS", pairingState: "paired", lastObservation: nil)
        await model.setSelectedDevice(newDevice)
        let afterDeviceChange = try await store.load()
        XCTAssertEqual(afterDeviceChange.selectedDevice?.id, newDevice.id)
        XCTAssertEqual(afterDeviceChange.lastOperation?.message, "Installed")
        XCTAssertEqual(afterDeviceChange.projects[0].lastInstallation?.artifactSHA256, "abc")
    }

    func testConcurrentViewModelAndOperationMutationsBothPersist() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let projectURL = directory.appendingPathComponent("Concurrent.xcodeproj", isDirectory: true)
        try FileManager.default.createDirectory(at: projectURL, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let project = TrustedProject(name: "Concurrent", kind: .xcodeProject,
                                     bookmark: try ProjectBookmarkAccess.bookmark(for: projectURL),
                                     buildSettings: ProjectBuildSettings(scheme: "App", configuration: "Debug", developmentTeam: nil))
        let file = directory.appendingPathComponent("library.json")
        try await ProjectLibraryStore(fileURL: file).save(LibrarySnapshot(projects: [project]))
        let model = await MainActor.run {
            ProjectLibraryViewModel(store: ProjectLibraryStore(fileURL: file), inspector: StaticProjectInspector())
        }
        await model.load()
        var trustedProject = project
        trustedProject.trustedForBuildScripts = true

        let gate = ConcurrentMutationGate(participants: 2)
        let operationStore = ProjectLibraryStore(fileURL: file)
        let device = DeviceSelection(id: "paired-phone", name: "Phone", platform: "iOS", pairingState: "paired", lastObservation: nil)
        async let projectChange: Void = {
            await gate.arrive()
            await model.update(trustedProject)
        }()
        async let operationChange: LibrarySnapshot = {
            await gate.arrive()
            return try await operationStore.update { snapshot in
                snapshot.selectedDevice = device
                snapshot.lastOperation = OperationResult(operationID: UUID(), stage: .completed,
                                                         message: "Operation completed", completedAt: .now, failureLogPath: nil)
            }
        }()
        _ = try await (projectChange, operationChange)

        let persisted = try await ProjectLibraryStore(fileURL: file).load()
        XCTAssertTrue(persisted.projects.first?.trustedForBuildScripts == true)
        XCTAssertEqual(persisted.selectedDevice?.id, device.id)
        XCTAssertEqual(persisted.lastOperation?.message, "Operation completed")
    }


    func testMultipleSchemesRequireChoiceAndTrustIsExplicitlySaved() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let projectURL = directory.appendingPathComponent("Multi.xcodeproj", isDirectory: true)
        try FileManager.default.createDirectory(at: projectURL, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("library.json")
        let model = await MainActor.run {
            ProjectLibraryViewModel(store: ProjectLibraryStore(fileURL: file), inspector: StaticProjectInspector())
        }
        await model.load()
        await model.addProject(at: projectURL)
        let first = await MainActor.run { model.projects.first }
        var project = try XCTUnwrap(first)
        XCTAssertEqual(project.buildSettings.scheme, "")
        XCTAssertFalse(project.trustedForBuildScripts)
        project.trustedForBuildScripts = true
        await model.update(project)
        _ = await model.select(scheme: "App", configuration: "Debug", for: project)
        let saved = try await ProjectLibraryStore(fileURL: file).load().projects[0]
        XCTAssertEqual(saved.buildSettings.scheme, "App")
        XCTAssertTrue(saved.trustedForBuildScripts)
    }

    func testLocateMovedProjectReplacesBookmarkAndRefreshesInspection() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let oldURL = directory.appendingPathComponent("Old.xcodeproj", isDirectory: true)
        let movedURL = directory.appendingPathComponent("Moved Project.xcodeproj", isDirectory: true)
        try FileManager.default.createDirectory(at: oldURL, withIntermediateDirectories: true)
        let oldBookmark = try ProjectBookmarkAccess.bookmark(for: oldURL)
        try FileManager.default.moveItem(at: oldURL, to: movedURL)
        defer { try? FileManager.default.removeItem(at: directory) }
        let project = TrustedProject(name: "Old", kind: .xcodeProject, bookmark: oldBookmark,
                                     buildSettings: ProjectBuildSettings(scheme: "App", configuration: "Debug", developmentTeam: nil),
                                     trustedForBuildScripts: true,
                                     lastInstallation: InstallationProvenance(deviceID: "device", bundleID: "com.example.app",
                                                                              artifactSHA256: "abc", embeddedProfileExpiry: nil,
                                                                              installedAt: Date(timeIntervalSince1970: 1),
                                                                              lastObservedAt: Date(timeIntervalSince1970: 2)))
        let file = directory.appendingPathComponent("library.json")
        try await ProjectLibraryStore(fileURL: file).save(LibrarySnapshot(projects: [project]))
        let model = await MainActor.run {
            ProjectLibraryViewModel(store: ProjectLibraryStore(fileURL: file), inspector: StaticProjectInspector())
        }
        await model.load()
        let located = await model.locate(project, at: movedURL)
        let refreshed = try XCTUnwrap(located)
        XCTAssertEqual(refreshed.bookmark.displayPath, movedURL.path)
        let cached = await MainActor.run { model.inspections[project.id] }
        XCTAssertNotNil(cached)
        let saved = try await ProjectLibraryStore(fileURL: file).load()
        XCTAssertEqual(saved.projects[0].bookmark.displayPath, movedURL.path)
        XCTAssertFalse(refreshed.trustedForBuildScripts)
        XCTAssertNil(refreshed.lastInstallation)
    }

    func testLocateSurvivesConcurrentOriginalBookmarkRenewal() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let originalURL = directory.appendingPathComponent("Original.xcodeproj", isDirectory: true)
        let locatedURL = directory.appendingPathComponent("Located.xcodeproj", isDirectory: true)
        try FileManager.default.createDirectory(at: originalURL, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: locatedURL, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        var staleBookmark = try ProjectBookmarkAccess.bookmark(for: originalURL)
        staleBookmark.isStale = true
        let project = TrustedProject(name: "Original", kind: .xcodeProject, bookmark: staleBookmark,
                                     buildSettings: ProjectBuildSettings(scheme: "App", configuration: "Debug"))
        let file = directory.appendingPathComponent("library.json")
        try await ProjectLibraryStore(fileURL: file).save(LibrarySnapshot(projects: [project]))
        let inspector = GatedLocateInspectionInspector(gatedURL: locatedURL)
        let model = await MainActor.run {
            ProjectLibraryViewModel(store: ProjectLibraryStore(fileURL: file), inspector: inspector)
        }
        await model.load()

        let locate = Task { await model.locate(project, at: locatedURL) }
        await inspector.waitForInspection(at: locatedURL)
        let originalInspection = await model.inspection(for: project)
        XCTAssertEqual(originalInspection?.schemes.first?.bundleIdentifier, "com.example.original")
        let renewed = await MainActor.run { model.projects.first }
        let renewedPath = try XCTUnwrap(renewed?.bookmark.displayPath)
        XCTAssertEqual(URL(fileURLWithPath: renewedPath).resolvingSymlinksInPath().standardizedFileURL.path,
                       originalURL.resolvingSymlinksInPath().standardizedFileURL.path)
        XCTAssertFalse(renewed?.bookmark.isStale ?? true)
        await inspector.releaseInspection(at: locatedURL)

        let locateResult = await locate.value
        let located = try XCTUnwrap(locateResult)
        XCTAssertEqual(located.bookmark.displayPath, locatedURL.path)
        let cached = await MainActor.run { model.inspections[project.id] }
        XCTAssertEqual(cached?.schemes.first?.bundleIdentifier, "com.example.located")
        let saved = try await ProjectLibraryStore(fileURL: file).load().projects[0]
        XCTAssertEqual(saved.bookmark.displayPath, locatedURL.path)
    }

    func testLatestLocateReconcilesCacheAfterEarlierWriteCompletes() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let originalURL = directory.appendingPathComponent("Original.xcodeproj", isDirectory: true)
        let firstURL = directory.appendingPathComponent("First.xcodeproj", isDirectory: true)
        let latestURL = directory.appendingPathComponent("Latest.xcodeproj", isDirectory: true)
        try FileManager.default.createDirectory(at: originalURL, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: firstURL, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: latestURL, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let project = TrustedProject(name: "Original", kind: .xcodeProject,
                                     bookmark: try ProjectBookmarkAccess.bookmark(for: originalURL),
                                     buildSettings: ProjectBuildSettings(scheme: "App", configuration: "Debug"))
        let store = FirstUpdateResponseGateStore(snapshot: LibrarySnapshot(projects: [project]))
        let inspector = GatedMultiLocateInspector()
        let model = await MainActor.run {
            ProjectLibraryViewModel(store: store, inspector: inspector)
        }
        await model.load()

        let firstLocate = Task { await model.locate(project, at: firstURL) }
        await inspector.waitForInspection(at: firstURL)
        await inspector.releaseInspection(at: firstURL)
        await store.waitForFirstUpdate()

        let latestLocate = Task { await model.locate(project, at: latestURL) }
        await inspector.waitForInspection(at: latestURL)
        await store.releaseFirstUpdate()
        let firstResult = await firstLocate.value
        XCTAssertNil(firstResult)
        let firstCache = await MainActor.run { model.inspections[project.id] }
        XCTAssertEqual(firstCache?.schemes.first?.bundleIdentifier, "com.example.first")
        await inspector.releaseInspection(at: latestURL)

        let latestResult = await latestLocate.value
        let located = try XCTUnwrap(latestResult)
        XCTAssertEqual(located.bookmark.displayPath, latestURL.path)
        let saved = try await store.load().projects[0]
        XCTAssertEqual(saved.bookmark.displayPath, latestURL.path)
        let cached = await MainActor.run { model.inspections[project.id] }
        XCTAssertEqual(cached?.schemes.first?.bundleIdentifier, "com.example.latest")
    }

    func testOlderLoadResponseCannotReplaceNewerMutation() async throws {
        let project = TrustedProject(name: "Fixture", kind: .xcodeProject,
            bookmark: ProjectBookmark(data: Data([1]), displayPath: "/tmp/Fixture.xcodeproj", isStale: false),
            buildSettings: ProjectBuildSettings(scheme: "App", configuration: "Debug"))
        let store = SecondLoadResponseGateStore(snapshot: LibrarySnapshot(projects: [project]))
        let model = await MainActor.run { ProjectLibraryViewModel(store: store, inspector: StaticProjectInspector()) }
        await model.load()
        let load = Task { await model.load() }
        await store.waitForSecondLoad()
        await model.remove(project)
        await store.releaseSecondLoad()
        await load.value
        let projects = await MainActor.run { model.projects }
        XCTAssertTrue(projects.isEmpty)
    }

    func testOlderMutationResponseCannotReplaceNewerLoad() async throws {
        let project = TrustedProject(name: "Fixture", kind: .xcodeProject,
            bookmark: ProjectBookmark(data: Data([1]), displayPath: "/tmp/Fixture.xcodeproj", isStale: false),
            buildSettings: ProjectBuildSettings(scheme: "App", configuration: "Debug"))
        let store = FirstUpdateResponseGateStore(snapshot: LibrarySnapshot(projects: [project]))
        let model = await MainActor.run { ProjectLibraryViewModel(store: store, inspector: StaticProjectInspector()) }
        await model.load()
        let mutation = Task { await model.setSelectedDevice(nil) }
        await store.waitForFirstUpdate()
        let date = Date(timeIntervalSince1970: 1_000_000_000)
        let provenance = InstallationProvenance(deviceID: "device", bundleID: "example.app", artifactSHA256: "new",
            embeddedProfileExpiry: date, installedAt: date, lastObservedAt: date)
        _ = try await store.update { $0.projects[0].lastInstallation = provenance }
        await model.load()
        let before = await MainActor.run { model.projects.first?.lastInstallation?.artifactSHA256 }
        XCTAssertEqual(before, "new")
        await store.releaseFirstUpdate()
        await mutation.value
        let after = await MainActor.run { model.projects.first?.lastInstallation?.artifactSHA256 }
        XCTAssertEqual(after, "new")
    }

    func testOlderMutationResponseCannotReplaceNewerLocateState() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let originalURL = directory.appendingPathComponent("Original.xcodeproj", isDirectory: true)
        let firstURL = directory.appendingPathComponent("First.xcodeproj", isDirectory: true)
        let latestURL = directory.appendingPathComponent("Latest.xcodeproj", isDirectory: true)
        try FileManager.default.createDirectory(at: originalURL, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: firstURL, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: latestURL, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let project = TrustedProject(name: "Original", kind: .xcodeProject,
                                     bookmark: try ProjectBookmarkAccess.bookmark(for: originalURL),
                                     buildSettings: ProjectBuildSettings(scheme: "App", configuration: "Debug"))
        let store = FirstUpdateResponseGateStore(snapshot: LibrarySnapshot(projects: [project]))
        let inspector = GatedMultiLocateInspector()
        let model = await MainActor.run {
            ProjectLibraryViewModel(store: store, inspector: inspector)
        }
        await model.load()

        let firstLocate = Task { await model.locate(project, at: firstURL) }
        await inspector.waitForInspection(at: firstURL)
        await inspector.releaseInspection(at: firstURL)
        await store.waitForFirstUpdate()

        let latestLocate = Task { await model.locate(project, at: latestURL) }
        await inspector.waitForInspection(at: latestURL)
        await inspector.releaseInspection(at: latestURL)
        let latestResult = await latestLocate.value
        let located = try XCTUnwrap(latestResult)
        XCTAssertEqual(located.bookmark.displayPath, latestURL.path)

        await store.releaseFirstUpdate()
        let firstResult = await firstLocate.value
        XCTAssertNil(firstResult)

        let saved = try await store.load().projects[0]
        XCTAssertEqual(saved.bookmark.displayPath, latestURL.path)
        let current = await MainActor.run { model.projects.first }
        XCTAssertEqual(current?.bookmark.displayPath, latestURL.path)
        let cached = await MainActor.run { model.inspections[project.id] }
        XCTAssertEqual(cached?.schemes.first?.bundleIdentifier, "com.example.latest")
    }

    func testLocateInspectionCannotBeOverwrittenByEarlierSuspendedLookup() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let oldURL = directory.appendingPathComponent("Old.xcodeproj", isDirectory: true)
        let newURL = directory.appendingPathComponent("New.xcodeproj", isDirectory: true)
        try FileManager.default.createDirectory(at: oldURL, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: newURL, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let project = TrustedProject(name: "Old", kind: .xcodeProject,
                                     bookmark: try ProjectBookmarkAccess.bookmark(for: oldURL),
                                     buildSettings: ProjectBuildSettings(scheme: "NewApp", configuration: "Debug", developmentTeam: nil))
        let file = directory.appendingPathComponent("library.json")
        try await ProjectLibraryStore(fileURL: file).save(LibrarySnapshot(projects: [project]))
        let inspector = GatedInspectionRaceInspector()
        let model = await MainActor.run {
            ProjectLibraryViewModel(store: ProjectLibraryStore(fileURL: file), inspector: inspector)
        }
        await model.load()

        let oldLookup = Task { await model.inspection(for: project) }
        await inspector.waitForOldInspection()
        let locateResult = await model.locate(project, at: newURL)
        XCTAssertNotNil(locateResult)
        let updateStateAfterLocate = await MainActor.run { model.updateChecks[project.id] }
        XCTAssertEqual(updateStateAfterLocate,
                       .unknown(nextStep: "Check for Updates to confirm the located project identity.", detail: nil))

        await inspector.releaseOldInspection()
        _ = await oldLookup.value

        let cached = await MainActor.run { model.inspections[project.id] }
        XCTAssertEqual(cached?.schemes.first?.bundleIdentifier, "com.example.new")
        let updateStateAfterOldCompletion = await MainActor.run { model.updateChecks[project.id] }
        XCTAssertEqual(updateStateAfterOldCompletion,
                       .unknown(nextStep: "Check for Updates to confirm the located project identity.", detail: nil))
    }

    func testUpdateCheckCacheCannotBeOverwrittenByEarlierInspectionLookup() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let projectURL = directory.appendingPathComponent("App.xcodeproj", isDirectory: true)
        try FileManager.default.createDirectory(at: projectURL, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let project = TrustedProject(name: "App", kind: .xcodeProject,
                                     bookmark: try ProjectBookmarkAccess.bookmark(for: projectURL),
                                     buildSettings: ProjectBuildSettings(scheme: "App", configuration: "Debug"))
        let file = directory.appendingPathComponent("library.json")
        try await ProjectLibraryStore(fileURL: file).save(LibrarySnapshot(projects: [project]))
        let inspector = GatedInspectionUpdateRaceInspector()
        let model = await MainActor.run {
            ProjectLibraryViewModel(store: ProjectLibraryStore(fileURL: file), inspector: inspector)
        }
        await model.load()

        let oldLookup = Task { await model.inspection(for: project) }
        await inspector.waitForOldInspection()
        let update = await model.checkForUpdates(project)
        XCTAssertEqual(update.state, .updated(bundleIdentifier: "com.example.fresh"))
        await inspector.releaseOldInspection()
        _ = await oldLookup.value

        let cached = await MainActor.run { model.inspections[project.id] }
        XCTAssertEqual(cached?.schemes.first?.bundleIdentifier, "com.example.fresh")
    }

    func testUpdateCheckFinishingDuringLocateDoesNotCancelRelocation() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let projectURL = directory.appendingPathComponent("App.xcodeproj", isDirectory: true)
        let locatedURL = directory.appendingPathComponent("Located.xcodeproj", isDirectory: true)
        try FileManager.default.createDirectory(at: projectURL, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: locatedURL, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let project = TrustedProject(name: "App", kind: .xcodeProject,
                                     bookmark: try ProjectBookmarkAccess.bookmark(for: projectURL),
                                     buildSettings: ProjectBuildSettings(scheme: "App", configuration: "Debug"))
        let file = directory.appendingPathComponent("library.json")
        try await ProjectLibraryStore(fileURL: file).save(LibrarySnapshot(projects: [project]))
        let inspector = GatedInspectionUpdateRaceInspector()
        let model = await MainActor.run {
            ProjectLibraryViewModel(store: ProjectLibraryStore(fileURL: file), inspector: inspector)
        }
        await model.load()

        let locate = Task { await model.locate(project, at: locatedURL) }
        await inspector.waitForOldInspection()
        let update = await model.checkForUpdates(project)
        XCTAssertEqual(update.state, .updated(bundleIdentifier: "com.example.fresh"))

        await inspector.releaseOldInspection()
        let locateResult = await locate.value
        let located = try XCTUnwrap(locateResult)
        XCTAssertEqual(located.bookmark.displayPath, locatedURL.path)

        let cached = await MainActor.run { model.inspections[project.id] }
        XCTAssertEqual(cached?.schemes.first?.bundleIdentifier, "com.example.located")
        let current = await MainActor.run { model.projects.first }
        XCTAssertEqual(current?.bookmark.displayPath, locatedURL.path)
    }

    func testLocateDifferentProjectClearsTrustAndInstallationProvenance() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let originalURL = directory.appendingPathComponent("Original.xcodeproj", isDirectory: true)
        let unrelatedURL = directory.appendingPathComponent("Unrelated.xcodeproj", isDirectory: true)
        try FileManager.default.createDirectory(at: originalURL, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: unrelatedURL, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let provenance = InstallationProvenance(deviceID: "device", bundleID: "com.example.app",
                                                artifactSHA256: "abc", embeddedProfileExpiry: nil,
                                                installedAt: Date(timeIntervalSince1970: 1),
                                                lastObservedAt: Date(timeIntervalSince1970: 2))
        let project = TrustedProject(name: "Original", kind: .xcodeProject,
                                     bookmark: try ProjectBookmarkAccess.bookmark(for: originalURL),
                                     buildSettings: ProjectBuildSettings(scheme: "App", configuration: "Debug", developmentTeam: nil),
                                     trustedForBuildScripts: true, lastInstallation: provenance)
        let file = directory.appendingPathComponent("library.json")
        try await ProjectLibraryStore(fileURL: file).save(LibrarySnapshot(projects: [project]))
        let model = await MainActor.run {
            ProjectLibraryViewModel(store: ProjectLibraryStore(fileURL: file), inspector: StaticProjectInspector())
        }
        await model.load()

        let result = await model.locate(project, at: unrelatedURL)
        let located = try XCTUnwrap(result)

        XCTAssertFalse(located.trustedForBuildScripts)
        XCTAssertNil(located.lastInstallation)
        let saved = try await ProjectLibraryStore(fileURL: file).load().projects[0]
        XCTAssertFalse(saved.trustedForBuildScripts)
        XCTAssertNil(saved.lastInstallation)
        XCTAssertEqual(saved.bookmark.displayPath, unrelatedURL.path)
    }

    func testLocateReplacedProjectAtSamePathClearsTrustAndInstallationProvenance() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let projectURL = directory.appendingPathComponent("Replaced.xcodeproj", isDirectory: true)
        try FileManager.default.createDirectory(at: projectURL, withIntermediateDirectories: true)
        let oldBookmark = try ProjectBookmarkAccess.bookmark(for: projectURL)
        try FileManager.default.removeItem(at: projectURL)
        try FileManager.default.createDirectory(at: projectURL, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let provenance = InstallationProvenance(deviceID: "device", bundleID: "com.example.app",
                                                artifactSHA256: "abc", embeddedProfileExpiry: nil,
                                                installedAt: Date(timeIntervalSince1970: 1),
                                                lastObservedAt: Date(timeIntervalSince1970: 2))
        let project = TrustedProject(name: "Replaced", kind: .xcodeProject, bookmark: oldBookmark,
                                     buildSettings: ProjectBuildSettings(scheme: "App", configuration: "Debug", developmentTeam: nil),
                                     trustedForBuildScripts: true, lastInstallation: provenance)
        let file = directory.appendingPathComponent("library.json")
        try await ProjectLibraryStore(fileURL: file).save(LibrarySnapshot(projects: [project]))
        let model = await MainActor.run {
            ProjectLibraryViewModel(store: ProjectLibraryStore(fileURL: file), inspector: StaticProjectInspector())
        }
        await model.load()

        let result = await model.locate(project, at: projectURL)
        let located = try XCTUnwrap(result)

        XCTAssertFalse(located.trustedForBuildScripts)
        XCTAssertNil(located.lastInstallation)
        let saved = try await ProjectLibraryStore(fileURL: file).load().projects[0]
        XCTAssertFalse(saved.trustedForBuildScripts)
        XCTAssertNil(saved.lastInstallation)
    }

    func testLocateSupersedesDelayedSelectionAndReconcilesNewProjectSettings() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let oldURL = directory.appendingPathComponent("Old.xcodeproj", isDirectory: true)
        let newURL = directory.appendingPathComponent("New.xcworkspace", isDirectory: true)
        try FileManager.default.createDirectory(at: oldURL, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: newURL, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let project = TrustedProject(name: "Old", kind: .xcodeProject,
                                     bookmark: try ProjectBookmarkAccess.bookmark(for: oldURL),
                                     buildSettings: ProjectBuildSettings(scheme: "OldApp", configuration: "Debug", developmentTeam: nil))
        let file = directory.appendingPathComponent("library.json")
        try await ProjectLibraryStore(fileURL: file).save(LibrarySnapshot(projects: [project]))
        let inspector = DelayedLocateInspector()
        let model = await MainActor.run {
            ProjectLibraryViewModel(store: ProjectLibraryStore(fileURL: file), inspector: inspector)
        }
        await model.load()
        let oldSelection = Task { await model.select(scheme: "OldApp", configuration: "Debug", for: project) }
        await inspector.waitForOldTeamRequest()

        let located = await model.locate(project, at: newURL)
        XCTAssertEqual(located?.buildSettings.scheme, "NewApp")
        XCTAssertEqual(located?.buildSettings.configuration, "Release")
        XCTAssertEqual(located?.buildSettings.developmentTeam, "NEWTEAM")
        await inspector.releaseOldTeamRequest()
        _ = await oldSelection.value

        let saved = try await ProjectLibraryStore(fileURL: file).load().projects[0]
        XCTAssertEqual(saved.kind, .xcodeWorkspace)
        XCTAssertEqual(saved.bookmark.displayPath, newURL.path)
        XCTAssertEqual(saved.buildSettings.scheme, "NewApp")
        XCTAssertEqual(saved.buildSettings.configuration, "Release")
        XCTAssertEqual(saved.buildSettings.developmentTeam, "NEWTEAM")
    }

    func testMarkedStaleBookmarkIsRenewedAndSavedOnInspection() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let projectURL = directory.appendingPathComponent("Stale.xcodeproj", isDirectory: true)
        try FileManager.default.createDirectory(at: projectURL, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        var bookmark = try ProjectBookmarkAccess.bookmark(for: projectURL)
        bookmark.isStale = true
        let project = TrustedProject(name: "Stale", kind: .xcodeProject, bookmark: bookmark,
                                     buildSettings: ProjectBuildSettings(scheme: "App", configuration: "Debug", developmentTeam: nil))
        let file = directory.appendingPathComponent("library.json")
        try await ProjectLibraryStore(fileURL: file).save(LibrarySnapshot(projects: [project]))
        let model = await MainActor.run {
            ProjectLibraryViewModel(store: ProjectLibraryStore(fileURL: file), inspector: StaticProjectInspector())
        }
        await model.load()
        _ = await model.inspection(for: project)
        let saved = try await ProjectLibraryStore(fileURL: file).load().projects[0]
        XCTAssertFalse(saved.bookmark.isStale)
        XCTAssertEqual(URL(fileURLWithPath: saved.bookmark.displayPath).resolvingSymlinksInPath().path,
                       projectURL.resolvingSymlinksInPath().path)
    }

    func testDelayedTeamLookupCannotRevertTrustOrNewerSelection() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let projectURL = directory.appendingPathComponent("Race.xcodeproj", isDirectory: true)
        try FileManager.default.createDirectory(at: projectURL, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let project = TrustedProject(name: "Race", kind: .xcodeProject,
                                     bookmark: try ProjectBookmarkAccess.bookmark(for: projectURL),
                                     buildSettings: ProjectBuildSettings(scheme: "App", configuration: "Debug", developmentTeam: nil))
        let file = directory.appendingPathComponent("library.json")
        try await ProjectLibraryStore(fileURL: file).save(LibrarySnapshot(projects: [project]))
        let inspector = DelayedTeamInspector()
        let model = await MainActor.run {
            ProjectLibraryViewModel(store: ProjectLibraryStore(fileURL: file), inspector: inspector)
        }
        await model.load()
        let delayedSelection = Task { await model.select(scheme: "App", configuration: "Debug", for: project) }
        await inspector.waitForDebugRequest()

        let current = await MainActor.run { model.project(id: project.id) }
        var trusted = try XCTUnwrap(current)
        trusted.trustedForBuildScripts = true
        await model.update(trusted)

        let newest = await model.select(scheme: "App", configuration: "Release", for: trusted)
        XCTAssertEqual(newest?.buildSettings.developmentTeam, "RELEASETEAM")
        XCTAssertTrue(newest?.trustedForBuildScripts == true)
        await inspector.releaseDebugRequest()
        _ = await delayedSelection.value

        let saved = try await ProjectLibraryStore(fileURL: file).load().projects[0]
        XCTAssertEqual(saved.buildSettings.configuration, "Release")
        XCTAssertEqual(saved.buildSettings.developmentTeam, "RELEASETEAM")
        XCTAssertTrue(saved.trustedForBuildScripts)
    }

    func testSuccessfulDelayedTeamLookupPreservesTrustUpdate() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let projectURL = directory.appendingPathComponent("TrustRace.xcodeproj", isDirectory: true)
        try FileManager.default.createDirectory(at: projectURL, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let project = TrustedProject(name: "TrustRace", kind: .xcodeProject,
                                     bookmark: try ProjectBookmarkAccess.bookmark(for: projectURL),
                                     buildSettings: ProjectBuildSettings(scheme: "App", configuration: "Debug", developmentTeam: nil))
        let file = directory.appendingPathComponent("library.json")
        try await ProjectLibraryStore(fileURL: file).save(LibrarySnapshot(projects: [project]))
        let inspector = DelayedTeamInspector()
        let model = await MainActor.run {
            ProjectLibraryViewModel(store: ProjectLibraryStore(fileURL: file), inspector: inspector)
        }
        await model.load()
        let selection = Task { await model.select(scheme: "App", configuration: "Debug", for: project) }
        await inspector.waitForDebugRequest()
        let current = await MainActor.run { model.project(id: project.id) }
        var trusted = try XCTUnwrap(current)
        trusted.trustedForBuildScripts = true
        await model.update(trusted)
        await inspector.releaseDebugRequest()
        let selected = await selection.value
        XCTAssertEqual(selected?.buildSettings.developmentTeam, "DEBUGTEAM")
        XCTAssertTrue(selected?.trustedForBuildScripts == true)
        let saved = try await ProjectLibraryStore(fileURL: file).load().projects[0]
        XCTAssertEqual(saved.buildSettings.configuration, "Debug")
        XCTAssertEqual(saved.buildSettings.developmentTeam, "DEBUGTEAM")
        XCTAssertTrue(saved.trustedForBuildScripts)
    }

    func testWriteFailureDoesNotReplaceExistingLibrary() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let blocker = directory.appendingPathComponent("not-a-directory")
        try Data("keep".utf8).write(to: blocker)
        let store = ProjectLibraryStore(fileURL: blocker.appendingPathComponent("library.json"))
        do { try await store.save(LibrarySnapshot()); XCTFail("Expected write failure") }
        catch { XCTAssertEqual(try Data(contentsOf: blocker), Data("keep".utf8)) }
    }

    func testFailedTransactionPreservesOriginalFileAndThrows() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let blocker = directory.appendingPathComponent("not-a-directory")
        let original = Data("keep".utf8)
        try original.write(to: blocker)
        let store = ProjectLibraryStore(fileURL: blocker.appendingPathComponent("library.json"))
        do {
            _ = try await store.update { $0.selectedDevice = DeviceSelection(id: "new", name: "Phone", platform: "iOS", pairingState: "paired", lastObservation: nil) }
            XCTFail("Expected transaction write failure")
        } catch {
            XCTAssertFalse(error.localizedDescription.isEmpty)
            XCTAssertEqual(try Data(contentsOf: blocker), original)
        }
    }

    func testBookmarkKeepsSourceInPlaceAndCanResolve() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let project = directory.appendingPathComponent("Example.xcodeproj", isDirectory: true)
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        let bookmark = try ProjectBookmarkAccess.bookmark(for: project)
        XCTAssertEqual(try ProjectBookmarkAccess.resolve(bookmark).url.standardizedFileURL, project.standardizedFileURL)
        XCTAssertTrue(FileManager.default.fileExists(atPath: project.path))
    }

    func testAddProjectReportsSuccessAndPersistsProjectName() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let projectURL = directory.appendingPathComponent("Sample Project.xcodeproj", isDirectory: true)
        try FileManager.default.createDirectory(at: projectURL, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let model = await MainActor.run {
            ProjectLibraryViewModel(store: ProjectLibraryStore(fileURL: directory.appendingPathComponent("library.json")),
                                    inspector: StaticProjectInspector())
        }
        await model.load()

        await model.addProject(at: projectURL)

        let outcome = await MainActor.run { model.addStatus }
        XCTAssertEqual(outcome, .added("Sample Project"))
        let saved = try await ProjectLibraryStore(fileURL: directory.appendingPathComponent("library.json")).load()
        XCTAssertEqual(saved.projects.map(\.name), ["Sample Project"])
    }

    func testAddProjectReportsAlreadyPresentWithoutDuplicating() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let projectURL = directory.appendingPathComponent("Existing.xcodeproj", isDirectory: true)
        try FileManager.default.createDirectory(at: projectURL, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let existing = TrustedProject(name: "Existing", kind: .xcodeProject,
                                      bookmark: try ProjectBookmarkAccess.bookmark(for: projectURL),
                                      buildSettings: ProjectBuildSettings(scheme: "App", configuration: "Debug"))
        let store = ProjectLibraryStore(fileURL: directory.appendingPathComponent("library.json"))
        try await store.save(LibrarySnapshot(projects: [existing]))
        let model = await MainActor.run { ProjectLibraryViewModel(store: store, inspector: StaticProjectInspector()) }
        await model.load()

        await model.addProject(at: projectURL)

        let outcome = await MainActor.run { model.addStatus }
        XCTAssertEqual(outcome, .alreadyPresent("Existing"))
        let saved = try await store.load()
        XCTAssertEqual(saved.projects.count, 1)
    }

    func testAddProjectReportsFailureWithoutOpeningMessageAlert() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let projectURL = directory.appendingPathComponent("Broken.xcodeproj", isDirectory: true)
        try FileManager.default.createDirectory(at: projectURL, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let model = await MainActor.run {
            ProjectLibraryViewModel(store: ProjectLibraryStore(fileURL: directory.appendingPathComponent("library.json")),
                                    inspector: FailedAddProjectInspector())
        }
        await model.load()

        await model.addProject(at: projectURL)

        let result = await MainActor.run { (model.addStatus, model.message, model.failure?.projectPath) }
        XCTAssertEqual(result.0, .failed("Could not add project"))
        XCTAssertNil(result.1)
        XCTAssertEqual(result.2, projectURL.path)
        let addFailure = await MainActor.run { model.addFailure }
        let addFailureID = await MainActor.run { model.addFailureID }
        await model.reportLibraryLoadFailure(NSError(domain: "LaterFailure", code: 2))
        let retainedAssociation = await MainActor.run { (model.addFailureID, model.failure?.id, model.addFailure) }
        XCTAssertEqual(retainedAssociation.0, addFailureID)
        XCTAssertNotEqual(retainedAssociation.1, addFailureID)
        XCTAssertEqual(retainedAssociation.2?.id, addFailure?.id)
        XCTAssertEqual(retainedAssociation.2?.message, "AppShelf could not add this project.")
        XCTAssertEqual(retainedAssociation.2?.diagnostic, "Fixture inspection failed")
        XCTAssertEqual(retainedAssociation.2?.projectPath, projectURL.path)
        var diagnostic = ProjectAddFailureDiagnostic()
        diagnostic.associate(failureID: try XCTUnwrap(addFailureID))
        diagnostic.save("/tmp/add-diagnostic.log", for: try XCTUnwrap(addFailureID))
        XCTAssertEqual(diagnostic.path, "/tmp/add-diagnostic.log")
    }

    func testAddProjectRemainsAddingThroughPersistenceAndRejectsOverlap() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let firstURL = directory.appendingPathComponent("First.xcodeproj", isDirectory: true)
        let secondURL = directory.appendingPathComponent("Second.xcodeproj", isDirectory: true)
        try FileManager.default.createDirectory(at: firstURL, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: secondURL, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = DelayedAddPersistenceStore()
        let model = await MainActor.run { ProjectLibraryViewModel(store: store, inspector: StaticProjectInspector()) }
        await model.load()

        let add = Task { await model.addProject(at: firstURL) }
        await store.waitForUpdate()
        await model.addProject(at: secondURL)
        let inProgress = await MainActor.run { (model.addStatus, model.isAddingProject) }
        XCTAssertEqual(inProgress.0, .adding)
        XCTAssertTrue(inProgress.1)

        await store.releaseUpdate()
        await add.value
        let result = await MainActor.run { (model.addStatus, model.isAddingProject) }
        XCTAssertEqual(result.0, .added("First"))
        XCTAssertFalse(result.1)
    }

    func testAddProjectPersistenceFailureLeavesTerminalFailure() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let projectURL = directory.appendingPathComponent("Sample.xcodeproj", isDirectory: true)
        try FileManager.default.createDirectory(at: projectURL, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let blocker = directory.appendingPathComponent("not-a-directory")
        try Data("keep".utf8).write(to: blocker)
        let model = await MainActor.run {
            ProjectLibraryViewModel(store: ProjectLibraryStore(fileURL: blocker.appendingPathComponent("library.json")),
                                    inspector: StaticProjectInspector())
        }
        await model.load()

        await model.addProject(at: projectURL)

        let result = await MainActor.run { (model.addStatus, model.isAddingProject, model.addFailureID) }
        XCTAssertEqual(result.0, .failed("Could not add project"))
        XCTAssertFalse(result.1)
        XCTAssertNotNil(result.2)
    }

    func testAddFailureDiagnosticIgnoresCompletionAfterAnotherAddBegins() {
        let oldFailureID = UUID()
        var diagnostic = ProjectAddFailureDiagnostic()
        diagnostic.associate(failureID: oldFailureID)
        diagnostic.beginAdd()

        diagnostic.save("/tmp/stale-diagnostic.log", for: oldFailureID)

        XCTAssertNil(diagnostic.failureID)
        XCTAssertNil(diagnostic.path)
    }

    func testAddProjectThatDisappearsDuringInspectionLeavesAddingState() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let projectURL = directory.appendingPathComponent("Vanishing.xcodeproj", isDirectory: true)
        try FileManager.default.createDirectory(at: projectURL, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let model = await MainActor.run {
            ProjectLibraryViewModel(store: ProjectLibraryStore(fileURL: directory.appendingPathComponent("library.json")),
                                    inspector: DisappearingProjectInspector())
        }
        await model.load()

        await model.addProject(at: projectURL)

        let result = await MainActor.run { (model.addStatus, model.isAddingProject, model.addFailureID, model.failure?.projectPath) }
        XCTAssertEqual(result.0, .failed("Could not add project"))
        XCTAssertFalse(result.1)
        XCTAssertNotNil(result.2)
        XCTAssertEqual(result.3, projectURL.path)
    }
}

private actor DelayedAddPersistenceStore: LibraryStore {
    private var snapshot = LibrarySnapshot()
    private var updateContinuation: CheckedContinuation<Void, Never>?
    private var updateWaiter: CheckedContinuation<Void, Never>?

    func load() async throws -> LibrarySnapshot { snapshot }
    func save(_ snapshot: LibrarySnapshot) async throws { self.snapshot = snapshot }

    func update(_ mutation: @Sendable (inout LibrarySnapshot) throws -> Void) async throws -> LibrarySnapshot {
        if let updateWaiter { updateWaiter.resume() }
        await withCheckedContinuation { updateContinuation = $0 }
        try mutation(&snapshot)
        return snapshot
    }

    func waitForUpdate() async {
        if updateContinuation != nil { return }
        await withCheckedContinuation { updateWaiter = $0 }
    }

    func releaseUpdate() {
        updateContinuation?.resume()
        updateContinuation = nil
    }
}

private struct FailedAddProjectInspector: ProjectInspector {
    func inspect(projectURL: URL, kind: ProjectKind) async throws -> ProjectInspection {
        throw NSError(domain: "ProjectInspectionFixture", code: 1,
                      userInfo: [NSLocalizedDescriptionKey: "Fixture inspection failed"])
    }
}

private struct DisappearingProjectInspector: ProjectInspector {
    func inspect(projectURL: URL, kind: ProjectKind) async throws -> ProjectInspection {
        try FileManager.default.removeItem(at: projectURL)
        return ProjectInspection(schemes: [])
    }
}

private struct StaticProjectInspector: ProjectInspector {
    func inspect(projectURL: URL, kind: ProjectKind) async throws -> ProjectInspection {
        ProjectInspection(schemes: [SchemeInspection(scheme: "App", configurations: ["Debug"], developmentTeam: nil),
                                     SchemeInspection(scheme: "Other", configurations: ["Debug"], developmentTeam: nil)])
    }
}

private actor GatedInspectionRaceInspector: ProjectInspector {
    private var oldContinuation: CheckedContinuation<Void, Never>?
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func inspect(projectURL: URL, kind: ProjectKind) async throws -> ProjectInspection {
        if projectURL.lastPathComponent == "Old.xcodeproj" {
            await withCheckedContinuation { continuation in
                oldContinuation = continuation
                waiters.forEach { $0.resume() }
                waiters.removeAll()
            }
            return ProjectInspection(schemes: [SchemeInspection(scheme: "NewApp", configurations: ["Debug"],
                                                                 developmentTeam: nil, bundleIdentifier: "com.example.old")])
        }
        return ProjectInspection(schemes: [SchemeInspection(scheme: "NewApp", configurations: ["Debug"],
                                                             developmentTeam: nil, bundleIdentifier: "com.example.new")])
    }

    func waitForOldInspection() async {
        if oldContinuation != nil { return }
        await withCheckedContinuation { waiters.append($0) }
    }

    func releaseOldInspection() { oldContinuation?.resume(); oldContinuation = nil }
}

private actor GatedInspectionUpdateRaceInspector: ProjectInspector {
    private var callCount = 0
    private var oldContinuation: CheckedContinuation<Void, Never>?
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func inspect(projectURL: URL, kind: ProjectKind) async throws -> ProjectInspection {
        callCount += 1
        if callCount == 1 {
            await withCheckedContinuation { continuation in
                oldContinuation = continuation
                waiters.forEach { $0.resume() }
                waiters.removeAll()
            }
            let bundleIdentifier = projectURL.lastPathComponent == "Located.xcodeproj"
                ? "com.example.located" : "com.example.stale"
            return ProjectInspection(schemes: [SchemeInspection(scheme: "App", configurations: ["Debug"],
                                                                 developmentTeam: nil, bundleIdentifier: bundleIdentifier)])
        }
        return ProjectInspection(schemes: [SchemeInspection(scheme: "App", configurations: ["Debug"],
                                                             developmentTeam: nil, bundleIdentifier: "com.example.fresh")])
    }

    func waitForOldInspection() async {
        if oldContinuation != nil { return }
        await withCheckedContinuation { waiters.append($0) }
    }

    func releaseOldInspection() { oldContinuation?.resume(); oldContinuation = nil }
}

private actor GatedLocateInspectionInspector: ProjectInspector {
    private let gatedURL: URL
    private var continuation: CheckedContinuation<Void, Never>?
    private var waiters: [CheckedContinuation<Void, Never>] = []

    init(gatedURL: URL) { self.gatedURL = gatedURL }

    func inspect(projectURL: URL, kind: ProjectKind) async throws -> ProjectInspection {
        if projectURL == gatedURL {
            await withCheckedContinuation { continuation in
                self.continuation = continuation
                waiters.forEach { $0.resume() }
                waiters.removeAll()
            }
            return Self.inspection(bundleIdentifier: "com.example.located")
        }
        return Self.inspection(bundleIdentifier: "com.example.original")
    }

    func waitForInspection(at url: URL) async {
        guard continuation == nil else { return }
        await withCheckedContinuation { waiters.append($0) }
    }

    func releaseInspection(at url: URL) {
        continuation?.resume()
        continuation = nil
    }

    private static func inspection(bundleIdentifier: String) -> ProjectInspection {
        ProjectInspection(schemes: [SchemeInspection(scheme: "App", configurations: ["Debug"],
                                                       developmentTeam: nil, bundleIdentifier: bundleIdentifier)])
    }
}

private actor GatedMultiLocateInspector: ProjectInspector {
    private var continuations: [String: CheckedContinuation<Void, Never>] = [:]
    private var waiters: [String: [CheckedContinuation<Void, Never>]] = [:]

    func inspect(projectURL: URL, kind: ProjectKind) async throws -> ProjectInspection {
        let key = projectURL.lastPathComponent
        await withCheckedContinuation { continuation in
            continuations[key] = continuation
            waiters.removeValue(forKey: key)?.forEach { $0.resume() }
        }
        let bundleIdentifier = switch key {
        case "First.xcodeproj": "com.example.first"
        case "Latest.xcodeproj": "com.example.latest"
        default: "com.example.unknown"
        }
        return ProjectInspection(schemes: [SchemeInspection(scheme: "App", configurations: ["Debug"],
                                                             developmentTeam: nil, bundleIdentifier: bundleIdentifier)])
    }

    func waitForInspection(at url: URL) async {
        let key = url.lastPathComponent
        guard continuations[key] == nil else { return }
        await withCheckedContinuation { waiters[key, default: []].append($0) }
    }

    func releaseInspection(at url: URL) {
        continuations.removeValue(forKey: url.lastPathComponent)?.resume()
    }
}

private actor SecondLoadResponseGateStore: LibraryStore {
    private var snapshot: LibrarySnapshot
    private var loadCount = 0
    private var continuation: CheckedContinuation<Void, Never>?
    private var waiters: [CheckedContinuation<Void, Never>] = []

    init(snapshot: LibrarySnapshot) { self.snapshot = snapshot }

    func load() async throws -> LibrarySnapshot {
        loadCount += 1
        let captured = snapshot
        if loadCount == 2 {
            await withCheckedContinuation { continuation in
                self.continuation = continuation
                waiters.forEach { $0.resume() }
                waiters.removeAll()
            }
        }
        return captured
    }

    func save(_ snapshot: LibrarySnapshot) async throws { self.snapshot = snapshot }
    func update(_ mutation: @Sendable (inout LibrarySnapshot) throws -> Void) async throws -> LibrarySnapshot {
        try mutation(&snapshot)
        return snapshot
    }
    func waitForSecondLoad() async {
        guard continuation == nil else { return }
        await withCheckedContinuation { waiters.append($0) }
    }
    func releaseSecondLoad() { continuation?.resume(); continuation = nil }
}

private actor FirstUpdateResponseGateStore: LibraryStore {
    private var snapshot: LibrarySnapshot
    private var firstUpdateContinuation: CheckedContinuation<Void, Never>?
    private var firstUpdateWaiters: [CheckedContinuation<Void, Never>] = []
    private var didGateFirstUpdate = false

    init(snapshot: LibrarySnapshot) { self.snapshot = snapshot }

    func load() async throws -> LibrarySnapshot { snapshot }

    func save(_ snapshot: LibrarySnapshot) async throws { self.snapshot = snapshot }

    func update(_ mutation: @Sendable (inout LibrarySnapshot) throws -> Void) async throws -> LibrarySnapshot {
        var latest = snapshot
        try mutation(&latest)
        snapshot = latest
        if !didGateFirstUpdate {
            didGateFirstUpdate = true
            await withCheckedContinuation { continuation in
                firstUpdateContinuation = continuation
                firstUpdateWaiters.forEach { $0.resume() }
                firstUpdateWaiters.removeAll()
            }
        }
        return latest
    }

    func waitForFirstUpdate() async {
        guard firstUpdateContinuation == nil else { return }
        await withCheckedContinuation { firstUpdateWaiters.append($0) }
    }

    func releaseFirstUpdate() {
        firstUpdateContinuation?.resume()
        firstUpdateContinuation = nil
    }
}

private struct FailedInventoryQueryFixture: DeviceService {
    func discoverPairedDevices() async throws -> [DeviceSelection] { [] }
    func listApps(deviceID: String) async throws -> [DeviceApp] { throw InventoryFixtureError.queryFailed }
    func install(appURL: URL, deviceID: String) async throws {}
    func launch(bundleID: String, deviceID: String) async throws {}
}

private enum InventoryFixtureError: Error { case queryFailed }

private actor ConcurrentMutationGate {
    private var remaining: Int
    private var continuations: [CheckedContinuation<Void, Never>] = []

    init(participants: Int) { remaining = participants }

    func arrive() async {
        remaining -= 1
        guard remaining > 0 else {
            continuations.forEach { $0.resume() }
            continuations.removeAll()
            return
        }
        await withCheckedContinuation { continuations.append($0) }
    }
}

private actor DelayedTeamInspector: ProjectInspector, ProjectConfigurationTeamResolving {
    private var debugContinuation: CheckedContinuation<Void, Never>?
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func inspect(projectURL: URL, kind: ProjectKind) async throws -> ProjectInspection {
        ProjectInspection(schemes: [SchemeInspection(scheme: "App", configurations: ["Debug", "Release"], developmentTeam: nil)])
    }

    func developmentTeam(projectURL: URL, kind: ProjectKind, scheme: String, configuration: String) async throws -> String? {
        guard configuration == "Debug" else { return "RELEASETEAM" }
        await withCheckedContinuation { continuation in
            debugContinuation = continuation
            waiters.forEach { $0.resume() }
            waiters.removeAll()
        }
        return "DEBUGTEAM"
    }

    func waitForDebugRequest() async {
        if debugContinuation != nil { return }
        await withCheckedContinuation { waiters.append($0) }
    }

    func releaseDebugRequest() { debugContinuation?.resume(); debugContinuation = nil }
}

private actor DelayedLocateInspector: ProjectInspector, ProjectConfigurationTeamResolving {
    private var oldContinuation: CheckedContinuation<Void, Never>?
    private var oldWaiters: [CheckedContinuation<Void, Never>] = []

    func inspect(projectURL: URL, kind: ProjectKind) async throws -> ProjectInspection {
        if kind == .xcodeWorkspace {
            return ProjectInspection(schemes: [SchemeInspection(scheme: "NewApp", configurations: ["Release"], developmentTeam: nil)])
        }
        return ProjectInspection(schemes: [SchemeInspection(scheme: "OldApp", configurations: ["Debug"], developmentTeam: nil)])
    }

    func developmentTeam(projectURL: URL, kind: ProjectKind, scheme: String, configuration: String) async throws -> String? {
        if scheme == "OldApp" {
            await withCheckedContinuation { continuation in
                oldContinuation = continuation
                oldWaiters.forEach { $0.resume() }
                oldWaiters.removeAll()
            }
            return "OLDTEAM"
        }
        return "NEWTEAM"
    }

    func waitForOldTeamRequest() async {
        if oldContinuation != nil { return }
        await withCheckedContinuation { oldWaiters.append($0) }
    }

    func releaseOldTeamRequest() { oldContinuation?.resume(); oldContinuation = nil }
}
