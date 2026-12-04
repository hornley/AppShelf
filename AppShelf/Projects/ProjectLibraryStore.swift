import Foundation

enum ProjectLibraryStoreError: LocalizedError {
    case unsupportedVersion(Int)

    var errorDescription: String? {
        switch self {
        case .unsupportedVersion(let version): "AppShelf found library schema version \(version), which it cannot read. The file was preserved. Back it up before updating AppShelf."
        }
    }
}

struct ProjectLibraryStore: LibraryStore {
    let fileURL: URL

    init(fileURL: URL? = nil) {
        self.fileURL = fileURL ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("AppShelf", isDirectory: true).appendingPathComponent("library.json")
    }

    func load() async throws -> LibrarySnapshot {
        try await LibraryFileTransactions.shared.load(fileURL: fileURL)
    }

    func save(_ snapshot: LibrarySnapshot) async throws {
        try await LibraryFileTransactions.shared.save(snapshot, fileURL: fileURL)
    }

    func update(_ mutation: @Sendable (inout LibrarySnapshot) throws -> Void) async throws -> LibrarySnapshot {
        try await LibraryFileTransactions.shared.update(fileURL: fileURL, mutation)
    }
}

/// One process-wide actor keeps read/modify/write transactions serialized even
/// when callers constructed separate stores for the same library file.
private actor LibraryFileTransactions {
    static let shared = LibraryFileTransactions()

    func load(fileURL: URL) throws -> LibrarySnapshot {
        var snapshot = try read(fileURL: fileURL)
        if snapshot.schemaVersion == 1 {
            snapshot.schemaVersion = LibrarySnapshot.currentSchemaVersion
            try write(snapshot, fileURL: fileURL)
        }
        return snapshot
    }

    func save(_ snapshot: LibrarySnapshot, fileURL: URL) throws {
        try write(snapshot, fileURL: fileURL)
    }

    func update(fileURL: URL, _ mutation: @Sendable (inout LibrarySnapshot) throws -> Void) throws -> LibrarySnapshot {
        var snapshot = try load(fileURL: fileURL)
        guard snapshot.schemaVersion == LibrarySnapshot.currentSchemaVersion else {
            throw ProjectLibraryStoreError.unsupportedVersion(snapshot.schemaVersion)
        }
        try mutation(&snapshot)
        try write(snapshot, fileURL: fileURL)
        return snapshot
    }

    private func read(fileURL: URL) throws -> LibrarySnapshot {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return LibrarySnapshot() }
        do {
            let snapshot = try JSONDecoder.libraryDecoder.decode(LibrarySnapshot.self, from: Data(contentsOf: fileURL))
            guard snapshot.schemaVersion == 1 || snapshot.schemaVersion == LibrarySnapshot.currentSchemaVersion else {
                throw ProjectLibraryStoreError.unsupportedVersion(snapshot.schemaVersion)
            }
            return snapshot
        } catch let error as ProjectLibraryStoreError { throw error }
        catch {
            throw NSError(domain: "AppShelf.ProjectLibrary", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "AppShelf could not read \(fileURL.path). The original file was preserved. Restore a backup or move the file aside to start a new library.", NSUnderlyingErrorKey: error])
        }
    }

    private func write(_ snapshot: LibrarySnapshot, fileURL: URL) throws {
        guard snapshot.schemaVersion == LibrarySnapshot.currentSchemaVersion else {
            throw ProjectLibraryStoreError.unsupportedVersion(snapshot.schemaVersion)
        }
        let data = try JSONEncoder.libraryEncoder.encode(snapshot)
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: fileURL, options: .atomic)
    }
}

private extension JSONEncoder {
    static var libraryEncoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }
}

private extension JSONDecoder {
    static var libraryDecoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
