import ARKit
import Foundation

/// Owns one session for the duration of the capture flow: its manifest on disk and the single
/// ARSession that the room scan and every task take run on.
///
/// Sharing one ARSession is what puts every take in the room's coordinate frame: RoomPlan is
/// handed this session, stopped with `pauseARSession: false`, and the take recorder re-runs the
/// same session with its own configuration and no reset options, so the world origin is kept.
/// If the app is relaunched between the room scan and a take, the recorder relocalizes against
/// the world map saved after the room scan instead.
@MainActor
final class SessionController: ObservableObject {
    @Published private(set) var manifest: SessionManifest
    @Published var error: String?

    let paths: SessionPaths
    let arSession = ARSession()

    /// True once the room scan has finished in this app run and the ARSession has kept tracking
    /// since. When false, takes must relocalize against the saved world map before recording.
    var roomFrameIsLive = false

    init(manifest: SessionManifest) {
        self.manifest = manifest
        self.paths = SessionStore.paths(for: manifest)
    }

    func update(_ change: (inout SessionManifest) -> Void) {
        var next = manifest
        change(&next)
        do {
            try SessionStore.save(next)
            manifest = next
        } catch {
            self.error = "Could not save session.json: \(error.localizedDescription)"
        }
    }

    func advance(to stage: SessionManifest.Stage) {
        update { $0.stage = stage }
    }

    // MARK: World map

    func saveWorldMap() async throws {
        let map: ARWorldMap = try await withCheckedThrowingContinuation { cont in
            arSession.getCurrentWorldMap { map, error in
                if let map { cont.resume(returning: map) } else {
                    cont.resume(throwing: error ?? CaptureError("ARKit returned no world map"))
                }
            }
        }
        let data = try NSKeyedArchiver.archivedData(withRootObject: map, requiringSecureCoding: true)
        try data.write(to: paths.worldMap, options: .atomic)
    }

    func loadWorldMap() throws -> ARWorldMap {
        let data = try Data(contentsOf: paths.worldMap)
        guard let map = try NSKeyedUnarchiver.unarchivedObject(ofClass: ARWorldMap.self, from: data) else {
            throw CaptureError("worldmap.arworldmap could not be decoded")
        }
        return map
    }
}

struct CaptureError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}
