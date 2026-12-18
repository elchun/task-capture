import Foundation
import RealityKit
// ObjectCaptureSession lives in RealityKit's SwiftUI cross-import overlay: it is only visible
// when both RealityKit and SwiftUI are imported.
import SwiftUI

/// Scans one object with Object Capture (three orbits at different heights), then reconstructs a
/// metric-scale USDZ model on device with Photogrammetry. The images are kept in the session so
/// the model can be rebuilt at higher detail on a Mac.
///
/// Object Capture runs its own camera session, so it must finish before the shared ARSession is
/// started for the room scan. That is why objects are the first step of a session.
@MainActor
final class ObjectScanModel: ObservableObject {
    static let passes = 3

    enum Phase {
        case capturing
        case reconstructing(Double)
        case done(ObjectEntry)
        case failed(String)
    }

    enum CaptureStep {
        case starting, ready, detecting, capturing, finishing, completed
        case failed(String)
    }

    @Published private(set) var phase: Phase = .capturing
    @Published private(set) var step: CaptureStep = .starting
    @Published private(set) var pass = 1
    @Published private(set) var passComplete = false
    @Published private(set) var session: ObjectCaptureSession?

    let name: String
    let slug: String
    private let paths: SessionPaths
    private var tasks: [Task<Void, Never>] = []

    init(name: String, paths: SessionPaths) {
        self.name = name
        self.slug = Slug.make(name)
        self.paths = paths
    }

    static var isSupported: Bool { ObjectCaptureSession.isSupported && PhotogrammetrySession.isSupported }

    func start() {
        let fm = FileManager.default
        let images = paths.objectImages(slug)
        let checkpoint = paths.objectCheckpoint(slug)
        // A retried scan of the same name starts clean.
        try? fm.removeItem(at: paths.objectDir(slug))
        try? fm.removeItem(at: checkpoint)
        do {
            try fm.createDirectory(at: images, withIntermediateDirectories: true)
            try fm.createDirectory(at: checkpoint.appendingPathComponent("capture"), withIntermediateDirectories: true)
        } catch {
            phase = .failed("Could not create folders: \(error.localizedDescription)")
            return
        }

        var configuration = ObjectCaptureSession.Configuration()
        configuration.checkpointDirectory = checkpoint.appendingPathComponent("capture")
        configuration.isOverCaptureEnabled = false

        let session = ObjectCaptureSession()
        session.start(imagesDirectory: images, configuration: configuration)
        self.session = session
        pass = 1
        passComplete = false
        phase = .capturing

        tasks.append(Task { [weak self] in
            for await state in session.stateUpdates {
                self?.handle(state)
            }
        })
        tasks.append(Task { [weak self] in
            for await completed in session.userCompletedScanPassUpdates {
                self?.passComplete = completed
            }
        })
    }

    private func handle(_ state: ObjectCaptureSession.CaptureState) {
        switch state {
        case .initializing: step = .starting
        case .ready: step = .ready
        case .detecting: step = .detecting
        case .capturing: step = .capturing
        case .finishing: step = .finishing
        case .completed:
            step = .completed
            Task { await reconstruct() }
        case .failed(let error):
            step = .failed(error.localizedDescription)
            phase = .failed("Object Capture failed: \(error.localizedDescription)")
        @unknown default:
            break
        }
    }

    // MARK: User actions, driven by the single primary button in ObjectScanView.

    func startDetecting() { _ = session?.startDetecting() }
    func resetDetection() { session?.resetDetection() }
    func startCapturing() { session?.startCapturing() }

    func nextPassOrFinish() {
        guard let session, passComplete else { return }
        if pass < Self.passes {
            session.beginNewScanPass()
            pass += 1
            passComplete = false
        } else {
            session.finish()
        }
    }

    func cancel() {
        session?.cancel()
        tearDown()
    }

    private func tearDown() {
        tasks.forEach { $0.cancel() }
        tasks.removeAll()
        session = nil
    }

    // MARK: Reconstruction

    private func reconstruct() async {
        // Release the capture session (and its camera) before Photogrammetry claims the memory.
        tearDown()
        phase = .reconstructing(0)

        let images = paths.objectImages(slug)
        let model = paths.objectModel(slug)
        var configuration = PhotogrammetrySession.Configuration()
        configuration.checkpointDirectory = paths.objectCheckpoint(slug).appendingPathComponent("photogrammetry")

        do {
            try FileManager.default.createDirectory(at: configuration.checkpointDirectory!, withIntermediateDirectories: true)
            let photogrammetry = try PhotogrammetrySession(input: images, configuration: configuration)
            try photogrammetry.process(requests: [.modelFile(url: model)])
            for try await output in photogrammetry.outputs {
                switch output {
                case .requestProgress(_, let fraction):
                    phase = .reconstructing(fraction)
                case .requestError(_, let error):
                    phase = .failed("Reconstruction failed: \(error.localizedDescription)")
                    return
                case .processingCancelled:
                    phase = .failed("Reconstruction was cancelled.")
                    return
                case .processingComplete:
                    finish(modelURL: model)
                    return
                default:
                    break
                }
            }
        } catch {
            phase = .failed("Reconstruction failed: \(error.localizedDescription)")
        }
    }

    private func finish(modelURL: URL) {
        guard FileManager.default.fileExists(atPath: modelURL.path) else {
            phase = .failed("Reconstruction finished without writing model.usdz.")
            return
        }
        let images = paths.objectImages(slug)
        let count = (try? FileManager.default.contentsOfDirectory(atPath: images.path).count) ?? 0
        try? FileManager.default.removeItem(at: paths.objectCheckpoint(slug))
        phase = .done(ObjectEntry(
            name: name,
            slug: slug,
            imagesDir: paths.relative(images),
            imageCount: count,
            model: paths.relative(modelURL)
        ))
    }
}
