import Foundation

@MainActor
final class ProjectLibraryViewModel: ObservableObject {
    @Published private(set) var projects: [TrustedProject] = []
    @Published var message: String?
    @Published private(set) var inspections: [UUID: ProjectInspection] = [:]

    private let store: any LibraryStore
    private let inspector: any ProjectInspector
    private var snapshot = LibrarySnapshot()
    private var hasLoaded = false
    private var selectionRequests: [UUID: UUID] = [:]

    init(store: any LibraryStore = ProjectLibraryStore(), inspector: any ProjectInspector) {
        self.store = store
        self.inspector = inspector
    }

    func load() async {
        do { snapshot = try await store.load(); projects = snapshot.projects; hasLoaded = true }
        catch { message = error.localizedDescription }
    }

    func addProject(at url: URL) async {
        guard requireLoaded() else { return }
        do {
            let bookmark = try ProjectBookmarkAccess.bookmark(for: url)
            let kind: ProjectKind = url.pathExtension.lowercased() == "xcworkspace" ? .xcodeWorkspace : .xcodeProject
            let latest = try await store.load()
            guard !latest.projects.contains(where: { $0.bookmark.displayPath == url.path }) else { return }
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            let inspection = try await inspector.inspect(projectURL: url, kind: kind)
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
            inspections[project.id] = inspection
            try await mutateLatest { snapshot in
                if !snapshot.projects.contains(where: { $0.bookmark.displayPath == url.path }) {
                    snapshot.projects.append(project)
                }
            }
            if inspection.schemes.count > 1 { message = "Choose a scheme in project settings." }
        } catch { message = error.localizedDescription }
    }

    func remove(_ project: TrustedProject) {
        guard requireLoaded() else { return }
        Task {
            do { try await mutateLatest { $0.projects.removeAll { $0.id == project.id } } }
            catch { message = error.localizedDescription }
        }
    }

    func update(_ project: TrustedProject) async {
        guard requireLoaded() else { return }
        do {
            try await mutateLatest { snapshot in
                guard let index = snapshot.projects.firstIndex(where: { $0.id == project.id }) else { return }
                var latest = snapshot.projects[index]
                latest.trustedForBuildScripts = project.trustedForBuildScripts
                snapshot.projects[index] = latest
            }
        } catch { message = error.localizedDescription }
    }

    func locate(_ project: TrustedProject, at url: URL) async -> TrustedProject? {
        guard requireLoaded() else { return nil }
        let locateRequest = UUID()
        selectionRequests[project.id] = locateRequest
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
            inspections[project.id] = inspection
            try await mutateLatest { snapshot in
                guard let index = snapshot.projects.firstIndex(where: { $0.id == project.id }) else { return }
                snapshot.projects[index].kind = updatedKind
                snapshot.projects[index].bookmark = updatedBookmark
                snapshot.projects[index].buildSettings = updatedSettings
                snapshot.projects[index].trustedForBuildScripts = updatedTrust
                snapshot.projects[index].lastInstallation = updatedInstallation
            }
            return snapshot.projects.first(where: { $0.id == project.id })
        } catch { message = error.localizedDescription; return nil }
    }

    func inspection(for project: TrustedProject) async -> ProjectInspection? {
        if let cached = inspections[project.id] { return cached }
        do {
            let resolved = try ProjectBookmarkAccess.resolve(project.bookmark)
            let access = resolved.url.startAccessingSecurityScopedResource()
            defer { if access { resolved.url.stopAccessingSecurityScopedResource() } }
            let result = try await inspector.inspect(projectURL: resolved.url, kind: project.kind)
            inspections[project.id] = result
            if resolved.isStale || project.bookmark.isStale {
                let bookmark = try ProjectBookmarkAccess.bookmark(for: resolved.url)
                try await mutateLatest { snapshot in
                    guard let index = snapshot.projects.firstIndex(where: { $0.id == project.id }) else { return }
                    snapshot.projects[index].bookmark = bookmark
                }
            }
            return result
        } catch { message = error.localizedDescription; return nil }
    }

    private func mutateLatest(_ mutation: @Sendable (inout LibrarySnapshot) throws -> Void) async throws {
        let latest = try await store.update { snapshot in try mutation(&snapshot) }
        snapshot = latest
        projects = latest.projects
    }

    func setSelectedDevice(_ device: DeviceSelection?) async {
        guard requireLoaded() else { return }
        do { try await mutateLatest { $0.selectedDevice = device } }
        catch { message = error.localizedDescription }
    }

    func select(scheme: String, configuration: String, for project: TrustedProject) async -> TrustedProject? {
        guard let current = snapshot.projects.first(where: { $0.id == project.id }) else { return nil }
        let requestID = UUID()
        selectionRequests[project.id] = requestID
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
                message = error.localizedDescription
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
        } catch { message = error.localizedDescription; return nil }
        return snapshot.projects.first(where: { $0.id == project.id })
    }

    func project(id: UUID) -> TrustedProject? { snapshot.projects.first { $0.id == id } }

    func bundleIdentifier(for project: TrustedProject) async -> String? {
        let inspection = await self.inspection(for: project)
        let selectedScheme = inspection?.schemes.first(where: { $0.scheme == project.buildSettings.scheme })
        return selectedScheme?.bundleIdentifier(for: project.buildSettings.configuration)
    }

    private func requireLoaded() -> Bool {
        guard hasLoaded else {
            message = "The saved library could not be loaded. AppShelf has blocked changes to protect it. Restore a backup or move the library file aside, then restart AppShelf."
            return false
        }
        return true
    }

}
