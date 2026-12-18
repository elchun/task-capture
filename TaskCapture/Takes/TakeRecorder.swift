import ARKit
import CoreMotion
import Foundation

/// Records task takes on the session's shared ARSession. Recording is only allowed while ARKit
/// tracking is normal, which after an app relaunch means "relocalized against the room's world
/// map", so every take is in the room scan's coordinate frame.
@MainActor
final class TakeRecorder: NSObject, ObservableObject {
    static let targetFPS = 30

    @Published private(set) var tracking = "Starting…"
    @Published private(set) var trackingIsNormal = false
    @Published private(set) var isRecording = false
    @Published private(set) var isFinishing = false
    @Published private(set) var elapsed: TimeInterval = 0
    @Published private(set) var thermalWarning: String?
    @Published var error: String?

    private let controller: SessionController
    private let delegateQueue = DispatchQueue(label: "TakeRecorder.arsession", qos: .userInteractive)
    private let motion = CMMotionManager()
    private let motionQueue = OperationQueue()
    private var configuration: ARWorldTrackingConfiguration?
    private var startedAt: Date?
    private var timer: Timer?
    private var pending: (id: String, description: String)?

    /// Owned by `delegateQueue`.
    nonisolated(unsafe) private var encoder: TakeEncoder?
    nonisolated(unsafe) private var lastUIUpdate: TimeInterval = 0

    init(controller: SessionController) {
        self.controller = controller
        super.init()
        motionQueue.qualityOfService = .userInitiated
        NotificationCenter.default.addObserver(self, selector: #selector(thermalChanged),
                                               name: ProcessInfo.thermalStateDidChangeNotification, object: nil)
    }

    func activate() {
        let session = controller.arSession
        session.delegateQueue = delegateQueue
        session.delegate = self

        let config = ARWorldTrackingConfiguration()
        config.frameSemantics = [.sceneDepth]
        config.worldAlignment = .gravity
        if !controller.roomFrameIsLive {
            do {
                config.initialWorldMap = try controller.loadWorldMap()
                tracking = "Point the camera around the room to relocalize."
            } catch {
                self.error = "Could not load the room's world map: \(error.localizedDescription)"
                return
            }
        }
        configuration = config
        // No reset options: when the room scan just ran on this session, its world origin is kept.
        session.run(config)
        controller.roomFrameIsLive = true
        thermalChanged()
    }

    func deactivate() {
        if isRecording { stop() }
        controller.arSession.pause()
        // A paused session may drift; the next activate relocalizes against the world map.
        controller.roomFrameIsLive = false
    }

    // MARK: Recording

    func start(description: String) {
        guard !isRecording, !isFinishing, trackingIsNormal, let configuration else { return }
        let number = (controller.manifest.takes.count) + 1
        let id = String(format: "take_%03d", number)
        let dir = controller.paths.takeDir(id)
        try? FileManager.default.removeItem(at: dir)
        let encoder: TakeEncoder
        do {
            encoder = try TakeEncoder(directory: dir, configuration: configuration, targetFPS: Self.targetFPS)
        } catch {
            self.error = "Could not start recording: \(error.localizedDescription)"
            return
        }
        pending = (id, description)
        delegateQueue.sync { self.encoder = encoder }
        startIMU(encoder)
        startedAt = Date()
        elapsed = 0
        isRecording = true
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, let startedAt = self.startedAt else { return }
                self.elapsed = Date().timeIntervalSince(startedAt)
            }
        }
    }

    func stop() {
        guard isRecording, let pending, let startedAt else { return }
        isRecording = false
        isFinishing = true
        timer?.invalidate()
        timer = nil
        motion.stopAccelerometerUpdates()
        motion.stopGyroUpdates()
        let controller = self.controller
        delegateQueue.async { [self] in
            let encoder = self.encoder
            self.encoder = nil
            let result = Result { try encoder?.finish() ?? TakeEncoder.Stats() }
            Task { @MainActor in
                self.isFinishing = false
                self.pending = nil
                self.startedAt = nil
                switch result {
                case .success(let stats):
                    let dir = controller.paths.takeDir(pending.id)
                    let entry = TakeEntry(
                        id: pending.id,
                        description: pending.description,
                        dir: controller.paths.relative(dir),
                        startedAt: startedAt,
                        duration: stats.duration,
                        frameCount: stats.savedFrames,
                        droppedFrames: stats.droppedFrames,
                        limitedTrackingFrames: stats.limitedTrackingFrames
                    )
                    controller.update { $0.takes.append(entry) }
                case .failure(let error):
                    try? FileManager.default.removeItem(at: controller.paths.takeDir(pending.id))
                    self.error = "The take was not saved: \(error.localizedDescription)"
                }
            }
        }
    }

    private func startIMU(_ encoder: TakeEncoder) {
        if motion.isAccelerometerAvailable {
            motion.accelerometerUpdateInterval = 1.0 / 200.0
            motion.startAccelerometerUpdates(to: motionQueue) { data, _ in
                if let data { encoder.addAccelerometer(data) }
            }
        }
        if motion.isGyroAvailable {
            motion.gyroUpdateInterval = 1.0 / 200.0
            motion.startGyroUpdates(to: motionQueue) { data, _ in
                if let data { encoder.addGyroscope(data) }
            }
        }
    }

    @objc private nonisolated func thermalChanged() {
        let state = ProcessInfo.processInfo.thermalState
        Task { @MainActor in
            switch state {
            case .serious: self.thermalWarning = "Phone is hot: frames may drop."
            case .critical: self.thermalWarning = "Phone is too hot. Stop and let it cool."
            default: self.thermalWarning = nil
            }
        }
    }
}

extension TakeRecorder: ARSessionDelegate {
    nonisolated func session(_ session: ARSession, didUpdate frame: ARFrame) {
        encoder?.add(frame: frame)
        // UI updates at ~5 Hz; never retain the frame past this call.
        guard frame.timestamp - lastUIUpdate > 0.2 else { return }
        lastUIUpdate = frame.timestamp
        let state = frame.camera.trackingState
        let normal: Bool
        if case .normal = state { normal = true } else { normal = false }
        let label = Self.describe(state)
        Task { @MainActor in
            self.trackingIsNormal = normal
            self.tracking = label
        }
    }

    nonisolated func sessionShouldAttemptRelocalization(_ session: ARSession) -> Bool { true }

    nonisolated func sessionWasInterrupted(_ session: ARSession) {
        Task { @MainActor in
            if self.isRecording {
                self.stop()
                self.error = "Recording stopped because the camera was interrupted."
            }
        }
    }

    nonisolated func session(_ session: ARSession, didFailWithError error: Error) {
        Task { @MainActor in
            if self.isRecording { self.stop() }
            self.error = "ARKit failed: \(error.localizedDescription)"
        }
    }

    nonisolated static func describe(_ state: ARCamera.TrackingState) -> String {
        switch state {
        case .normal: return "Tracking OK"
        case .notAvailable: return "Tracking unavailable"
        case .limited(.relocalizing): return "Relocalizing: point the camera at parts of the room you scanned."
        case .limited(.initializing): return "Initializing tracking…"
        case .limited(.excessiveMotion): return "Moving too fast"
        case .limited(.insufficientFeatures): return "Not enough detail in view"
        case .limited: return "Tracking limited"
        }
    }
}
