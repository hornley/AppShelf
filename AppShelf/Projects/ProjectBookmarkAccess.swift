import AppKit
import Foundation

enum ProjectBookmarkError: LocalizedError {
    case unsupportedLocation
    case missingLocation

    var errorDescription: String? {
        switch self {
        case .unsupportedLocation: "Choose an .xcodeproj or .xcworkspace."
        case .missingLocation: "The project location is unavailable. Choose Locate to find it again."
        }
    }
}

struct ResolvedProjectBookmark: Sendable {
    var url: URL
    var isStale: Bool
}

enum ProjectBookmarkAccess {
    @MainActor
    static func chooseProject() -> URL? {
        let panel = NSOpenPanel()
        let delegate = ProjectPackagePanelDelegate()
        panel.title = "Add Xcode Project"
        panel.message = "Choose an Xcode project or workspace to trust. Xcode build scripts can run when you build it."
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.treatsFilePackagesAsDirectories = false
        panel.allowsMultipleSelection = false
        // Xcode's package extensions may resolve to undeclared dynamic UTTypes,
        // so filter candidates by URL in the delegate instead of UTType here.
        panel.allowedContentTypes = []
        panel.delegate = delegate
        guard panel.runModal() == .OK, let url = panel.url,
              isValidProjectPackage(url) else { return nil }
        return url
    }

    static func isValidProjectPackage(_ url: URL) -> Bool {
        let fileManager = FileManager.default
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            return false
        }

        switch url.pathExtension.lowercased() {
        case "xcodeproj":
            return isRegularFile(at: url.appendingPathComponent("project.pbxproj"), fileManager: fileManager)
        case "xcworkspace":
            return isRegularFile(at: url.appendingPathComponent("contents.xcworkspacedata"), fileManager: fileManager)
        default:
            return false
        }
    }

    private static func isRegularFile(at url: URL, fileManager: FileManager) -> Bool {
        var isDirectory: ObjCBool = false
        return fileManager.fileExists(atPath: url.path, isDirectory: &isDirectory) && !isDirectory.boolValue
    }

    static func bookmark(for url: URL) throws -> ProjectBookmark {
        guard ["xcodeproj", "xcworkspace"].contains(url.pathExtension.lowercased()) else {
            throw ProjectBookmarkError.unsupportedLocation
        }
        let data = try url.bookmarkData(options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil)
        return ProjectBookmark(data: data, displayPath: url.path, isStale: false)
    }

    static func resolve(_ bookmark: ProjectBookmark) throws -> ResolvedProjectBookmark {
        var stale = false
        let url = try URL(resolvingBookmarkData: bookmark.data, options: [.withSecurityScope], relativeTo: nil, bookmarkDataIsStale: &stale)
        guard FileManager.default.fileExists(atPath: url.path) else { throw ProjectBookmarkError.missingLocation }
        return ResolvedProjectBookmark(url: url, isStale: stale)
    }

    static func locate(replacing bookmark: ProjectBookmark, with url: URL) throws -> ProjectBookmark {
        try self.bookmark(for: url)
    }
}

private final class ProjectPackagePanelDelegate: NSObject, NSOpenSavePanelDelegate {
    func panel(_ sender: Any, validate url: URL) throws {
        guard ProjectBookmarkAccess.isValidProjectPackage(url) else {
            throw NSError(
                domain: "AppShelf.ProjectPicker",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: ProjectBookmarkError.unsupportedLocation.localizedDescription]
            )
        }
    }
}
