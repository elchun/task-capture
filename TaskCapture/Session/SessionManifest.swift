import Foundation
import UIKit

/// `session.json` at the root of every session folder. The layout is documented in docs/format.md;
/// tools/taskcapture/session.py reads it. Bump `formatVersion` on any breaking change.
struct SessionManifest: Codable {
    static let formatVersion = "task-capture/1"

    enum Stage: String, Codable {
        case objects   // scanning objects with Object Capture
        case room      // scanning the room with RoomPlan
        case takes     // recording task takes in the room's coordinate frame
        case finished
    }

    var format: String = SessionManifest.formatVersion
    var id: String
    var createdAt: Date
    var device: DeviceInfo
    var stage: Stage = .objects
    var objects: [ObjectEntry] = []
    var room: RoomEntry?
    var takes: [TakeEntry] = []
}

struct DeviceInfo: Codable {
    var model: String
    var systemVersion: String
    var appVersion: String

    @MainActor
    static func current() -> DeviceInfo {
        var systemInfo = utsname()
        uname(&systemInfo)
        let model = withUnsafeBytes(of: &systemInfo.machine) { raw in
            String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
        }
        let app = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        return DeviceInfo(model: model, systemVersion: UIDevice.current.systemVersion, appVersion: app)
    }
}

/// One object scanned with Object Capture. Paths are relative to the session folder.
struct ObjectEntry: Codable, Identifiable, Hashable {
    var id: String { slug }
    var name: String
    var slug: String
    var imagesDir: String
    var imageCount: Int
    /// On-device Photogrammetry result. Metric scale, arbitrary object frame.
    var model: String?
}

/// The RoomPlan scan. Its ARKit world frame is the frame every take's poses are expressed in.
struct RoomEntry: Codable {
    var usdz: String
    var json: String
    var worldMap: String
}

struct TakeEntry: Codable, Identifiable, Hashable {
    var id: String
    var description: String
    var dir: String
    var startedAt: Date
    var duration: Double
    var frameCount: Int
    /// Frames ARKit delivered that the encoder could not keep up with.
    var droppedFrames: Int
    /// Saved frames whose tracking state was not `.normal`.
    var limitedTrackingFrames: Int
}

/// Paths inside one session folder.
struct SessionPaths {
    let root: URL

    var manifest: URL { root.appendingPathComponent("session.json") }
    var objectsDir: URL { root.appendingPathComponent("objects", isDirectory: true) }
    var roomDir: URL { root.appendingPathComponent("room", isDirectory: true) }
    var takesDir: URL { root.appendingPathComponent("takes", isDirectory: true) }

    func objectDir(_ slug: String) -> URL { objectsDir.appendingPathComponent(slug, isDirectory: true) }
    func objectImages(_ slug: String) -> URL { objectDir(slug).appendingPathComponent("images", isDirectory: true) }
    func objectModel(_ slug: String) -> URL { objectDir(slug).appendingPathComponent("model.usdz") }

    /// Object Capture and Photogrammetry checkpoints are large and only useful on device, so they
    /// live in Caches and are never exported.
    var checkpointsRoot: URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        return caches.appendingPathComponent("checkpoints/\(root.lastPathComponent)", isDirectory: true)
    }

    func objectCheckpoint(_ slug: String) -> URL {
        checkpointsRoot.appendingPathComponent(slug, isDirectory: true)
    }

    var roomUSDZ: URL { roomDir.appendingPathComponent("room.usdz") }
    var roomJSON: URL { roomDir.appendingPathComponent("room.json") }
    var worldMap: URL { roomDir.appendingPathComponent("worldmap.arworldmap") }

    func takeDir(_ id: String) -> URL { takesDir.appendingPathComponent(id, isDirectory: true) }

    func relative(_ url: URL) -> String {
        let base = root.standardizedFileURL.path
        let full = url.standardizedFileURL.path
        precondition(full.hasPrefix(base + "/"), "\(full) is not inside \(base)")
        return String(full.dropFirst(base.count + 1))
    }
}

enum Slug {
    /// "Red mug #2" -> "red_mug_2"
    static func make(_ name: String) -> String {
        let lowered = name.lowercased()
        var out = ""
        var lastWasSep = false
        for ch in lowered.unicodeScalars {
            if CharacterSet.alphanumerics.contains(ch) && ch.isASCII {
                out.unicodeScalars.append(ch)
                lastWasSep = false
            } else if !lastWasSep && !out.isEmpty {
                out.append("_")
                lastWasSep = true
            }
        }
        while out.hasSuffix("_") { out.removeLast() }
        return out.isEmpty ? "object" : out
    }
}
