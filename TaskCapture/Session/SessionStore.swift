import Foundation

/// Sessions live in Documents/sessions/<id>/, which is visible in Finder and the Files app
/// (UIFileSharingEnabled). The manifest on disk is the only source of truth: there is no database.
@MainActor
final class SessionStore: ObservableObject {
    @Published private(set) var sessions: [SessionManifest] = []

    static var sessionsRoot: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("sessions", isDirectory: true)
    }

    static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        e.dateEncodingStrategy = .iso8601
        e.keyEncodingStrategy = .convertToSnakeCase
        return e
    }()

    static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        d.keyDecodingStrategy = .convertFromSnakeCase
        return d
    }()

    func reload() {
        let fm = FileManager.default
        try? fm.createDirectory(at: Self.sessionsRoot, withIntermediateDirectories: true)
        let dirs = (try? fm.contentsOfDirectory(at: Self.sessionsRoot, includingPropertiesForKeys: nil)) ?? []
        sessions = dirs.compactMap { dir in
            guard let data = try? Data(contentsOf: SessionPaths(root: dir).manifest) else { return nil }
            return try? Self.decoder.decode(SessionManifest.self, from: data)
        }
        .sorted { $0.createdAt > $1.createdAt }
    }

    func create() throws -> SessionManifest {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        let now = Date()
        let id = formatter.string(from: now)
        let paths = SessionPaths(root: Self.sessionsRoot.appendingPathComponent(id, isDirectory: true))
        let fm = FileManager.default
        for dir in [paths.objectsDir, paths.roomDir, paths.takesDir] {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        let manifest = SessionManifest(id: id, createdAt: now, device: .current())
        try Self.save(manifest)
        reload()
        return manifest
    }

    func delete(_ manifest: SessionManifest) {
        let paths = Self.paths(for: manifest)
        try? FileManager.default.removeItem(at: paths.root)
        try? FileManager.default.removeItem(at: paths.checkpointsRoot)
        reload()
    }

    static func paths(for manifest: SessionManifest) -> SessionPaths {
        SessionPaths(root: sessionsRoot.appendingPathComponent(manifest.id, isDirectory: true))
    }

    static func save(_ manifest: SessionManifest) throws {
        let data = try encoder.encode(manifest)
        try data.write(to: paths(for: manifest).manifest, options: .atomic)
    }
}
