import Foundation

enum ProjectUpdateCheckState: Equatable {
    case checking
    case updated(bundleIdentifier: String)
    case unknown(nextStep: String, detail: String?)

    var bundleIdentifier: String? {
        if case .updated(let identifier) = self { return identifier }
        return nil
    }
}

struct ProjectUpdateCheckRequest: Equatable {
    let projectID: UUID
    let bookmark: Data
    let scheme: String
    let configuration: String
    let generation: UUID
}

struct ProjectUpdateCheckResult {
    let request: ProjectUpdateCheckRequest
    let state: ProjectUpdateCheckState?
    var failureOutput: CommandOutput? = nil
    var failureProjectPath: String? = nil
}

struct ProjectLibraryFailure: Identifiable {
    let id = UUID()
    let message: String
    let diagnostic: String
    let output: CommandOutput?
    let projectPath: String?
}

enum ProjectAddStatus: Equatable {
    case adding
    case added(String)
    case alreadyPresent(String)
    case failed(String)
}

struct ProjectAddFailureDiagnostic: Equatable {
    private(set) var failureID: UUID?
    private(set) var path: String?

    mutating func beginAdd() {
        failureID = nil
        path = nil
    }

    mutating func associate(failureID: UUID) {
        self.failureID = failureID
        path = nil
    }

    mutating func save(_ path: String?, for failureID: UUID) {
        guard self.failureID == failureID else { return }
        self.path = path
    }
}

@MainActor
final class ProjectLibraryViewModel: ObservableObject {
    @Published private(set) var projects: [TrustedProject] = []
    @Published var message: String?
    @Published private(set) var failure: ProjectLibraryFailure?
    @Published private(set) var addFailure: ProjectLibraryFailure?
    @Published private(set) var addStatus: ProjectAddStatus?
    @Published private(set) var addFailureID: UUID?
    @Published private(set) var inspections: [UUID: ProjectInspection] = [:]
    @Published private(set) var updateChecks: [UUID: ProjectUpdateCheckState] = [:]

    private let store: any LibraryStore
    private let inspector: any ProjectInspector
    private var snapshot = LibrarySnapshot()
    private var hasLoaded = false
    private var selectionRequests: [UUID: UUID] = [:]
    private var updateRequests: [UUID: UUID] = [:]
    private var updateFailureOutputs: [UUID: (request: ProjectUpdateCheckRequest, output: CommandOutput?, projectPath: String?)] = [:]
    private var inspectionRequests: [UUID: UUID] = [:]
    private var inspectionCacheWrites: [UUID: UUID] = [:]
    private var mutationResponseGeneration: UInt64 = 0
    private var appliedMutationResponseGeneration: UInt64 = 0
    private var addRequestID: UUID?

    init(store: any LibraryStore = ProjectLibraryStore(), inspector: any ProjectInspector) {
        self.store = store
        self.inspector = inspector
    }

    var isAddingProject: Bool { addRequestID != nil }

    func load() async {
        do { snapshot = try await store.load(); projects = snapshot.projects; hasLoaded = true }
        catch { recordFailure("AppShelf could not load the project library.", error: error) }
    }

    func reportLibraryLoadFailure(_ error: Error) {
        recordFailure("AppShelf could not load the project library.", error: error)
    }

    func addProject(at url: URL) async {
        guard addRequestID == nil else { return }
        let requestID = UUID()
        addRequestID = requestID
        addStatus = .adding
        addFailureID = nil
        addFailure = nil
        guard hasLoaded else {
            addStatus = .failed("Could not add project")
            addRequestID = nil
            _ = requireLoaded()
            return
        }
        do {
            let bookmark = try ProjectBookmarkAccess.bookmark(for: url)
            let kind: ProjectKind = url.pathExtension.lowercased() == "xcworkspace" ? .xcodeWorkspace : .xcodeProject
            let latest = try await store.load()
            guard addRequestID == requestID else { return }
            if let existing = latest.projects.first(where: { $0.bookmark.displayPath == url.path }) {
                addStatus = .alreadyPresent(existing.name)
                addRequestID = nil
                return
            }
#if DEBUG
            if ProcessInfo.processInfo.environment["APPSHELF_QA_PROJECT_ADD_DELAY"] == "1" {
                try await Task.sleep(for: .seconds(2))
                guard !Task.isCancelled, addRequestID == requestID else { return }
            }
#endif
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            let inspection = try await inspector.inspect(projectURL: url, kind: kind)
            guard FileManager.default.fileExists(atPath: url.path) else {
                throw CocoaError(.fileNoSuchFile, userInfo: [NSFilePathErrorKey: url.path])
            }
            let firstScheme = inspection.schemes.count == 1 ? inspection.schemes[0] : nil
            let configuration = firstScheme?.configurations.first ?? "Debug"
            let team: String?
            if let firstScheme, let resolver = inspector as? any ProjectConfigurationTeamResolving {
                team = try await resolver.developmentTeam(projectURL: url, kind: kind, scheme: firstScheme.scheme, configuration: configuration)
            } else { team = nil }
            let project = TrustedProject(name: url.deletingPathExtension().lastPathComponent, kind: kind, bookmark: bookmark,
                                         buildSettings: ProjectBuildSettings(scheme: firstScheme?.scheme ?? "",
                                                                             configuration: configuration,
                                                                             developmentTeam: team))
            guard addRequestID == requestID else { return }
            guard FileManager.default.fileExists(atPath: url.path) else {
                throw CocoaError(.fileNoSuchFile, userInfo: [NSFilePathErrorKey: url.path])
            }
            try await mutateLatest { snapshot in
                if !snapshot.projects.contains(where: { $0.bookmark.displayPath == url.path }) {
                    snapshot.projects.append(project)
                }
            }
            guard addRequestID == requestID else { return }
            if let added = snapshot.projects.first(where: { $0.bookmark.displayPath == url.path }) {
                if added.id == project.id {
                    inspections[added.id] = inspection
                    addStatus = .added(added.name)
                } else {
                    addStatus = .alreadyPresent(added.name)
                }
            } else {
                let error = NSError(domain: "AppShelf.ProjectLibrary", code: 2,
                                    userInfo: [NSLocalizedDescriptionKey: "The project was not present after saving."])
                addStatus = .failed("Could not add project")
                recordFailure("AppShelf could not add this project.", error: error, projectPath: url.path, showsMessage: false)
                addFailureID = failure?.id
                addFailure = failure
            }
            addRequestID = nil
        } catch is CancellationError {
            guard addRequestID == requestID else { return }
            addRequestID = nil
            addStatus = nil
        } catch {
            guard addRequestID == requestID else { return }
            addStatus = .failed("Could not add project")
            addRequestID = nil
            recordFailure("AppShelf could not add this project.", error: error, projectPath: url.path, showsMessage: false)
            addFailureID = failure?.id
            addFailure = failure
        }
    }

    func remove(_ project: TrustedProject) async {
        guard requireLoaded() else { return }
        do {
            try await mutateLatest { $0.projects.removeAll { $0.id == project.id } }
            updateRequests.removeValue(forKey: project.id)
            updateFailureOutputs.removeValue(forKey: project.id)
            updateChecks.removeValue(forKey: project.id)
            inspections.removeValue(forKey: project.id)
        } catch {
            recordFailure("AppShelf could not remove this project.", error: error, projectPath: project.bookmark.displayPath)
        }
    }

    @discardableResult
    func update(_ project: TrustedProject) async -> Bool {
        guard requireLoaded() else { return false }
        do {
            try await mutateLatest { snapshot in
                guard let index = snapshot.projects.firstIndex(where: { $0.id == project.id }) else { return }
                var latest = snapshot.projects[index]
                latest.trustedForBuildScripts = project.trustedForBuildScripts
                snapshot.projects[index] = latest
            }
            return snapshot.projects.contains { $0.id == project.id && $0.trustedForBuildScripts == project.trustedForBuildScripts }
        } catch { recordFailure("AppShelf could not save this project’s settings.", error: error, projectPath: project.bookmark.displayPath); return false }
    }

    func locate(_ project: TrustedProject, at url: URL) async -> TrustedProject? {
        guard requireLoaded() else { return nil }
        let locateRequest = UUID()
        guard snapshot.projects.contains(where: { $0.id == project.id }) else { return nil }
        selectionRequests[project.id] = locateRequest
        updateRequests[project.id] = UUID()
        updateFailureOutputs.removeValue(forKey: project.id)
        updateChecks[project.id] = .unknown(nextStep: "Check for Updates to confirm the located project identity.", detail: nil)
        inspectionRequests[project.id] = UUID()
        do {
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            let kind: ProjectKind = url.pathExtension.lowercased() == "xcworkspace" ? .xcodeWorkspace : .xcodeProject
            let inspection = try await inspector.inspect(projectURL: url, kind: kind)
            guard let current = snapshot.projects.first(where: { $0.id == project.id }) else { return nil }
            let bookmark = try ProjectBookmarkAccess.locate(replacing: current.bookmark, with: url)
            let selected = inspection.schemes.first(where: { $0.scheme == current.buildSettings.scheme })
                ?? (inspection.schemes.count == 1 ? inspection.schemes[0] : nil)
            let configurations = selected?.configurations ?? []
            let configuration = configurations.contains(current.buildSettings.configuration)
                ? current.buildSettings.configuration : (configurations.first ?? "Debug")
            let team: String?
            if let selected, let resolver = inspector as? any ProjectConfigurationTeamResolving {
                team = try await resolver.developmentTeam(projectURL: url, kind: kind,
                                                          scheme: selected.scheme, configuration: configuration)
            } else { team = nil }
            guard let currentAfterLookup = snapshot.projects.first(where: { $0.id == project.id }) else { return nil }
            guard selectionRequests[project.id] == locateRequest else { return nil }
            var updated = currentAfterLookup
            updated.bookmark = bookmark
            updated.kind = kind
            updated.buildSettings.scheme = selected?.scheme ?? ""
            updated.buildSettings.configuration = configuration
            updated.buildSettings.developmentTeam = team
            updated.trustedForBuildScripts = false
            updated.lastInstallation = nil
            let updatedKind = updated.kind
            let updatedBookmark = updated.bookmark
            let updatedSettings = updated.buildSettings
            let updatedTrust = updated.trustedForBuildScripts
            let updatedInstallation = updated.lastInstallation
            guard !Task.isCancelled,
                  selectionRequests[project.id] == locateRequest,
                  snapshot.projects.contains(where: { $0.id == project.id }) else { return nil }
            try await mutateLatest { snapshot in
                guard let index = snapshot.projects.firstIndex(where: { $0.id == project.id }) else { return }
                snapshot.projects[index].kind = updatedKind
                snapshot.projects[index].bookmark = updatedBookmark
                snapshot.projects[index].buildSettings = updatedSettings
                snapshot.projects[index].trustedForBuildScripts = updatedTrust
                snapshot.projects[index].lastInstallation = updatedInstallation
            }
            guard let committed = snapshot.projects.first(where: { $0.id == project.id }),
                  sameBookmark(committed.bookmark, updatedBookmark), committed.kind == updatedKind else { return nil }
            inspectionRequests[project.id] = UUID()
            inspectionCacheWrites[project.id] = UUID()
            updateRequests[project.id] = UUID()
            updateFailureOutputs.removeValue(forKey: project.id)
            inspections.removeValue(forKey: project.id)
            updateChecks[project.id] = .unknown(nextStep: "Check for Updates to confirm the located project identity.", detail: nil)
            inspections[project.id] = inspection
            guard selectionRequests[project.id] == locateRequest else { return nil }
            return snapshot.projects.first(where: { $0.id == project.id })
        } catch {
            guard selectionRequests[project.id] == locateRequest else { return nil }
            recordFailure("AppShelf could not inspect the selected project location.", error: error, projectPath: url.path)
            return nil
        }
    }

    func inspection(for project: TrustedProject) async -> ProjectInspection? {
        if let cached = inspections[project.id] { return cached }
        let requestID = UUID()
        inspectionCacheWrites[project.id] = requestID
        let requestedBookmark = project.bookmark
        let requestedKind = project.kind
        inspectionRequests[project.id] = requestID
        do {
            let resolved = try ProjectBookmarkAccess.resolve(requestedBookmark)
            let access = resolved.url.startAccessingSecurityScopedResource()
            defer { if access { resolved.url.stopAccessingSecurityScopedResource() } }
            let result = try await inspector.inspect(projectURL: resolved.url, kind: requestedKind)
            guard !Task.isCancelled,
                  inspectionRequests[project.id] == requestID,
                  inspectionCacheWrites[project.id] == requestID,
                  let current = snapshot.projects.first(where: { $0.id == project.id }),
                  sameBookmark(current.bookmark, requestedBookmark), current.kind == requestedKind else { return nil }
            if resolved.isStale || requestedBookmark.isStale {
                let bookmark = try ProjectBookmarkAccess.bookmark(for: resolved.url)
                try await mutateLatest { snapshot in
                    guard let index = snapshot.projects.firstIndex(where: {
                        $0.id == project.id && $0.bookmark.data == requestedBookmark.data
                            && $0.bookmark.displayPath == requestedBookmark.displayPath
                            && $0.bookmark.isStale == requestedBookmark.isStale && $0.kind == requestedKind
                    }) else { return }
                    snapshot.projects[index].bookmark = bookmark
                }
            }
            guard !Task.isCancelled,
                  inspectionRequests[project.id] == requestID,
                  inspectionCacheWrites[project.id] == requestID,
                  let current = snapshot.projects.first(where: { $0.id == project.id }),
                  sameBookmark(current.bookmark, requestedBookmark) || current.bookmark.displayPath == resolved.url.path,
                  current.kind == requestedKind else { return nil }
            inspections[project.id] = result
            return result
        } catch { recordFailure("AppShelf could not inspect this project.", error: error, projectPath: project.bookmark.displayPath); return nil }
    }

    private func mutateLatest(_ mutation: @Sendable (inout LibrarySnapshot) throws -> Void) async throws {
        mutationResponseGeneration += 1
        let requestGeneration = mutationResponseGeneration
        let latest = try await store.update { snapshot in try mutation(&snapshot) }
        guard requestGeneration >= appliedMutationResponseGeneration else { return }
        appliedMutationResponseGeneration = requestGeneration
        snapshot = latest
        projects = latest.projects
    }

    func setSelectedDevice(_ device: DeviceSelection?) async {
        guard requireLoaded() else { return }
        invalidateUpdateRequests()
        do { try await mutateLatest { $0.selectedDevice = device } }
        catch { recordFailure("AppShelf could not save the selected iPhone.", error: error) }
    }

    func select(scheme: String, configuration: String, for project: TrustedProject) async -> TrustedProject? {
        guard let current = snapshot.projects.first(where: { $0.id == project.id }) else { return nil }
        let requestID = UUID()
        inspectionCacheWrites[project.id] = requestID
        selectionRequests[project.id] = requestID
        updateRequests[project.id] = UUID()
        updateFailureOutputs.removeValue(forKey: project.id)
        updateChecks[project.id] = .unknown(nextStep: "Check for Updates to confirm the selected project identity.", detail: nil)
        let team: String?
        if let resolver = inspector as? any ProjectConfigurationTeamResolving {
            do {
                let url = try ProjectBookmarkAccess.resolve(current.bookmark).url
                let access = url.startAccessingSecurityScopedResource()
                defer { if access { url.stopAccessingSecurityScopedResource() } }
                team = try await resolver.developmentTeam(projectURL: url, kind: current.kind,
                                                          scheme: scheme, configuration: configuration)
            } catch {
                guard selectionRequests[project.id] == requestID else { return nil }
                recordFailure("AppShelf could not inspect this project configuration.", error: error, projectPath: current.bookmark.displayPath)
                return nil
            }
        } else {
            team = nil
        }
        guard selectionRequests[project.id] == requestID else { return nil }
        do {
            try await mutateLatest { snapshot in
                guard let index = snapshot.projects.firstIndex(where: { $0.id == project.id }) else { return }
                snapshot.projects[index].buildSettings.scheme = scheme
                snapshot.projects[index].buildSettings.configuration = configuration
                snapshot.projects[index].buildSettings.developmentTeam = team
            }
        } catch { recordFailure("AppShelf could not save this project configuration.", error: error, projectPath: current.bookmark.displayPath); return nil }
        updateRequests[project.id] = UUID()
        updateFailureOutputs.removeValue(forKey: project.id)
        updateChecks[project.id] = .unknown(nextStep: "Check for Updates to confirm the selected project identity.", detail: nil)
        return snapshot.projects.first(where: { $0.id == project.id })
    }

    func project(id: UUID) -> TrustedProject? { snapshot.projects.first { $0.id == id } }

    func bundleIdentifier(for project: TrustedProject) async -> String? {
        if let state = updateChecks[project.id] { return state.bundleIdentifier }
        let inspection = inspections[project.id]
        let selectedScheme = inspection?.schemes.first(where: { $0.scheme == project.buildSettings.scheme })
        return selectedScheme?.bundleIdentifier(for: project.buildSettings.configuration)
    }

    func checkForUpdates(_ project: TrustedProject) async -> ProjectUpdateCheckResult {
        var failureOutput: CommandOutput?
        var failureProjectPath: String?
        let requestID = UUID()
        let request = ProjectUpdateCheckRequest(projectID: project.id, bookmark: project.bookmark.data,
                                               scheme: project.buildSettings.scheme, configuration: project.buildSettings.configuration,
                                               generation: requestID)
        inspectionCacheWrites[project.id] = requestID
        updateRequests[project.id] = requestID
        updateFailureOutputs.removeValue(forKey: project.id)
        updateChecks[project.id] = .checking
        let nextStep = "Open Project Details, correct the selected scheme and configuration, or locate the project again."
        do {
            try Task.checkCancellation()
            let resolved = try ProjectBookmarkAccess.resolve(project.bookmark)
            failureProjectPath = resolved.url.path
            let access = resolved.url.startAccessingSecurityScopedResource()
            defer { if access { resolved.url.stopAccessingSecurityScopedResource() } }
            let fresh = try await inspector.inspect(projectURL: resolved.url, kind: project.kind)
            try Task.checkCancellation()
            guard updateRequests[project.id] == requestID,
                  inspectionCacheWrites[project.id] == requestID,
                  let current = snapshot.projects.first(where: { $0.id == project.id }),
                  current.bookmark.data == request.bookmark,
                  current.buildSettings.scheme == request.scheme,
                  current.buildSettings.configuration == request.configuration else { return ProjectUpdateCheckResult(request: request, state: nil) }
            inspections[project.id] = fresh
            guard let scheme = fresh.schemes.first(where: { $0.scheme == project.buildSettings.scheme }),
                  scheme.configurations.contains(project.buildSettings.configuration),
                  let bundleID = scheme.bundleIdentifier(for: project.buildSettings.configuration), !bundleID.isEmpty else {
                throw ProjectUpdateCheckError.selectionUnavailable
            }
            guard updateRequests[project.id] == requestID,
                  inspectionCacheWrites[project.id] == requestID,
                  let current = snapshot.projects.first(where: { $0.id == project.id }),
                  current.bookmark.data == request.bookmark,
                  current.buildSettings.scheme == request.scheme,
                  current.buildSettings.configuration == request.configuration else { return ProjectUpdateCheckResult(request: request, state: nil) }
            updateChecks[project.id] = .updated(bundleIdentifier: bundleID)
        } catch {
            if Task.isCancelled {
                if updateRequests[project.id] == requestID { updateChecks[project.id] = .unknown(nextStep: "Check for Updates again when ready.", detail: nil) }
                return ProjectUpdateCheckResult(request: request, state: nil)
            }
            guard updateRequests[project.id] == requestID,
                  inspectionCacheWrites[project.id] == requestID,
                  let current = snapshot.projects.first(where: { $0.id == project.id }),
                  current.bookmark.data == request.bookmark,
                  current.buildSettings.scheme == request.scheme,
                  current.buildSettings.configuration == request.configuration else { return ProjectUpdateCheckResult(request: request, state: nil) }
            if !(error is ProjectUpdateCheckError) { inspections.removeValue(forKey: project.id) }
            failureOutput = (error as? XcodeProjectInspectionError)?.commandOutput
            updateFailureOutputs[project.id] = (request, failureOutput, failureProjectPath)
            updateChecks[project.id] = .unknown(nextStep: nextStep, detail: error.localizedDescription)
        }
        return ProjectUpdateCheckResult(request: request, state: updateChecks[project.id], failureOutput: failureOutput,
                                        failureProjectPath: failureProjectPath)
    }

    func isCurrent(_ request: ProjectUpdateCheckRequest) -> Bool {
        updateRequests[request.projectID] == request.generation &&
            snapshot.projects.first(where: { $0.id == request.projectID })?.bookmark.data == request.bookmark &&
            snapshot.projects.first(where: { $0.id == request.projectID })?.buildSettings.scheme == request.scheme &&
            snapshot.projects.first(where: { $0.id == request.projectID })?.buildSettings.configuration == request.configuration
    }

    func currentUpdateRequest(for project: TrustedProject) -> ProjectUpdateCheckRequest? {
        guard let generation = updateRequests[project.id] else { return nil }
        return ProjectUpdateCheckRequest(projectID: project.id, bookmark: project.bookmark.data,
                                         scheme: project.buildSettings.scheme, configuration: project.buildSettings.configuration,
                                         generation: generation)
    }

    func failureOutput(for request: ProjectUpdateCheckRequest) -> CommandOutput? {
        guard isCurrent(request), let retained = updateFailureOutputs[request.projectID], retained.request == request else { return nil }
        return retained.output
    }

    func failureProjectPath(for request: ProjectUpdateCheckRequest) -> String? {
        guard isCurrent(request), let retained = updateFailureOutputs[request.projectID], retained.request == request else { return nil }
        return retained.projectPath
    }

    func checkAllProjectsForUpdates() async {
        if !hasLoaded { await load() }
        guard hasLoaded else { return }
        for candidate in projects where candidate.kind == .xcodeProject || candidate.kind == .xcodeWorkspace {
            guard !Task.isCancelled else { return }
            guard let current = snapshot.projects.first(where: { $0.id == candidate.id }) else { continue }
            await checkForUpdates(current)
            guard !Task.isCancelled else { return }
        }
    }

    private func invalidateUpdateRequests() {
        for project in projects {
            updateRequests[project.id] = UUID()
            updateFailureOutputs.removeValue(forKey: project.id)
            if case .checking? = updateChecks[project.id] {
                updateChecks[project.id] = .unknown(nextStep: "Check for Updates to confirm the current project identity.", detail: nil)
            }
        }
    }

    private func requireLoaded() -> Bool {
        guard hasLoaded else {
            message = "The saved library could not be loaded. AppShelf has blocked changes to protect it. Restore a backup or move the library file aside, then restart AppShelf."
            return false
        }
        return true
    }

    private func recordFailure(_ message: String, error: Error, projectPath: String? = nil, showsMessage: Bool = true) {
        let inspectionError = error as? XcodeProjectInspectionError
        let path = projectPath ?? (error as? CocoaError)?.filePath
        failure = ProjectLibraryFailure(message: message,
                                        diagnostic: (error as? OperationError)?.diagnostic ?? error.localizedDescription,
                                        output: inspectionError?.commandOutput ?? (error as? OperationError)?.failureCommandOutput,
                                        projectPath: path)
        if showsMessage { self.message = message }
    }

    private func sameBookmark(_ lhs: ProjectBookmark, _ rhs: ProjectBookmark) -> Bool {
        lhs.data == rhs.data && lhs.displayPath == rhs.displayPath && lhs.isStale == rhs.isStale
    }

}

private enum ProjectUpdateCheckError: LocalizedError {
    case selectionUnavailable
    var errorDescription: String? {
        "The selected scheme or configuration is no longer an eligible iOS app target, or its bundle identifier is empty."
    }
}
