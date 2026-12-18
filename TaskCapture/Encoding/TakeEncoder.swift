//
//  TakeEncoder.swift
//  Adapted from Stray Scanner's DatasetEncoder (Kenneth Blomqvist, MIT).
//
//  Writes one take folder:
//    rgb.mp4, depth/NNNNNN.png, confidence/NNNNNN.png, distortion/NNNNNN.bin,
//    odometry.csv, imu.csv, camera_matrix.csv
//  A frame is either written to every per-frame file or to none of them, so video frame N,
//  odometry row N and depth/NNNNNN.png always describe the same instant.
//

import ARKit
import CoreMotion
import Foundation

final class TakeEncoder {
    struct Stats {
        var savedFrames = 0
        var droppedFrames = 0
        var limitedTrackingFrames = 0
        var firstTimestamp: TimeInterval?
        var lastTimestamp: TimeInterval?
        var duration: Double {
            guard let a = firstTimestamp, let b = lastTimestamp else { return 0 }
            return b - a
        }
    }

    let directory: URL
    private let rgb: VideoEncoder
    private let depth: DepthEncoder
    private let confidence: ConfidenceEncoder
    private let odometry: OdometryEncoder
    private let imu: IMUEncoder
    private let distortion: DistortionEncoder
    private let frameInterval: Int
    private let queue = DispatchQueue(label: "TakeEncoder.encode", qos: .userInitiated)
    private let imuQueue = DispatchQueue(label: "TakeEncoder.imu")
    private let group = DispatchGroup()
    /// At most this many frames wait for encoding. ARKit stalls if the app retains too many
    /// ARFrames, so beyond this we drop frames and count them.
    private let inFlight = DispatchSemaphore(value: 3)

    // Touched only from the ARSession delegate queue.
    private var arrivedFrames = 0
    private var droppedFrames = 0
    // Touched only from `queue`.
    private var stats = Stats()
    private var lastIntrinsics: simd_float3x3?
    private var encodingFailed = false
    // Touched only from `imuQueue`.
    private var latestAccel: (Double, simd_double3)?
    private var latestGyro: (Double, simd_double3)?

    init(directory: URL, configuration: ARWorldTrackingConfiguration, targetFPS: Int) throws {
        self.directory = directory
        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        let format = configuration.videoFormat
        frameInterval = max(1, format.framesPerSecond / targetFPS)
        rgb = VideoEncoder(file: directory.appendingPathComponent("rgb.mp4"),
                           width: format.imageResolution.width, height: format.imageResolution.height)
        depth = DepthEncoder(outDirectory: directory.appendingPathComponent("depth", isDirectory: true))
        confidence = ConfidenceEncoder(outDirectory: directory.appendingPathComponent("confidence", isDirectory: true))
        odometry = try OdometryEncoder(url: directory.appendingPathComponent("odometry.csv"))
        imu = try IMUEncoder(url: directory.appendingPathComponent("imu.csv"))
        distortion = DistortionEncoder(datasetDirectory: directory)
        if rgb.status == .error { throw CaptureError("Could not start the video writer.") }
    }

    /// Call from the ARSession delegate queue.
    func add(frame: ARFrame) {
        arrivedFrames += 1
        guard (arrivedFrames - 1) % frameInterval == 0 else { return }
        guard let sceneDepth = frame.sceneDepth, let conf = sceneDepth.confidenceMap else {
            droppedFrames += 1
            return
        }
        guard inFlight.wait(timeout: .now()) == .success else {
            droppedFrames += 1
            return
        }
        group.enter()
        queue.async { [self] in
            defer {
                inFlight.signal()
                group.leave()
            }
            guard rgb.add(buffer: frame.capturedImage, timestamp: frame.timestamp) else {
                encodingFailed = rgb.status == .error
                return
            }
            let n = stats.savedFrames
            depth.encodeFrame(frame: sceneDepth.depthMap, frameNumber: n)
            confidence.encodeFrame(frame: conf, frameNumber: n)
            odometry.add(frame: frame, frameNumber: n)
            distortion.add(frame: frame, currentFrame: n)
            stats.savedFrames += 1
            if case .normal = frame.camera.trackingState {} else { stats.limitedTrackingFrames += 1 }
            stats.firstTimestamp = stats.firstTimestamp ?? frame.timestamp
            stats.lastTimestamp = frame.timestamp
            lastIntrinsics = frame.camera.intrinsics
        }
    }

    // MARK: IMU (called from CoreMotion's operation queue)

    func addAccelerometer(_ data: CMAccelerometerData) {
        // CoreMotion reports g; imu.csv is m/s^2 like Stray Scanner's docs promise.
        let a = simd_double3(data.acceleration.x, data.acceleration.y, data.acceleration.z) * 9.80665
        imuQueue.async { [self] in
            latestAccel = (data.timestamp, a)
            flushIMU()
        }
    }

    func addGyroscope(_ data: CMGyroData) {
        let w = simd_double3(data.rotationRate.x, data.rotationRate.y, data.rotationRate.z)
        imuQueue.async { [self] in
            latestGyro = (data.timestamp, w)
            flushIMU()
        }
    }

    private func flushIMU() {
        guard let a = latestAccel, let g = latestGyro else { return }
        imu.add(timestamp: max(a.0, g.0), linear: a.1, angular: g.1)
        latestAccel = nil
        latestGyro = nil
    }

    /// Blocks until every file is closed. Call off the main thread, after the last `add`.
    func finish() throws -> Stats {
        group.wait()
        var result: Stats!
        queue.sync {
            rgb.finish()
            odometry.done()
            distortion.done()
            writeCameraMatrix()
            result = stats
        }
        imuQueue.sync { imu.done() }
        result.droppedFrames = droppedFrames
        if encodingFailed || rgb.status == .error { throw CaptureError("Writing rgb.mp4 failed.") }
        if depth.status != .allGood { throw CaptureError("Writing depth frames failed.") }
        if confidence.status != .allGood { throw CaptureError("Writing confidence frames failed.") }
        if result.savedFrames == 0 { throw CaptureError("No frames were recorded.") }
        return result
    }

    private func writeCameraMatrix() {
        guard let k = lastIntrinsics else { return }
        // simd matrices are column-major; write rows.
        let rows = (0..<3).map { r in "\(k[0][r]), \(k[1][r]), \(k[2][r])" }
        try? rows.joined(separator: "\n").write(to: directory.appendingPathComponent("camera_matrix.csv"),
                                                atomically: true, encoding: .utf8)
    }
}
