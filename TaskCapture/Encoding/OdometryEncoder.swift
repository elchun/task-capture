//
//  OdometryEncoder.swift
//  Adapted from Stray Scanner (Kenneth Blomqvist, MIT).
//
//  One row per saved frame. Poses are camera-to-world in the ARKit world frame of the room scan
//  (Y up, metres). The quaternion is the Stray Scanner convention: ARKit's camera rotated 180°
//  about its x axis, i.e. an OpenCV-style camera (x right, y down, z forward).
//

import ARKit
import Foundation

final class OdometryEncoder {
    static let header = "timestamp, frame, x, y, z, qx, qy, qz, qw, fx, fy, cx, cy, distortion_center_x, distortion_center_y, tracking_state\n"

    private let q_AC = simd_quatf(ix: 1.0, iy: 0.0, iz: 0.0, r: 0.0)
    private let fileHandle: FileHandle
    let path: URL

    init(url: URL) throws {
        self.path = url
        try OdometryEncoder.header.write(to: url, atomically: true, encoding: .utf8)
        self.fileHandle = try FileHandle(forWritingTo: url)
        try fileHandle.seekToEnd()
    }

    func add(frame: ARFrame, frameNumber: Int) {
        let transform = frame.camera.transform
        let t = transform.columns.3
        let q = (simd_quatf(transform) * q_AC).vector
        let k = frame.camera.intrinsics
        let center = frame.capturedDepthData?.cameraCalibrationData?.lensDistortionCenter
        let dcx = center.map { "\($0.x)" } ?? ""
        let dcy = center.map { "\($0.y)" } ?? ""
        let line = "\(frame.timestamp), \(String(format: "%06d", frameNumber)), \(t.x), \(t.y), \(t.z), "
            + "\(q.x), \(q.y), \(q.z), \(q.w), \(k.columns.0.x), \(k.columns.1.y), \(k.columns.2.x), \(k.columns.2.y), "
            + "\(dcx), \(dcy), \(Self.trackingLabel(frame.camera.trackingState))\n"
        fileHandle.write(line.data(using: .utf8)!)
    }

    func done() {
        try? fileHandle.close()
    }

    static func trackingLabel(_ state: ARCamera.TrackingState) -> String {
        switch state {
        case .normal: return "normal"
        case .notAvailable: return "not_available"
        case .limited(let reason):
            switch reason {
            case .initializing: return "limited_initializing"
            case .relocalizing: return "limited_relocalizing"
            case .excessiveMotion: return "limited_excessive_motion"
            case .insufficientFeatures: return "limited_insufficient_features"
            @unknown default: return "limited_other"
            }
        }
    }
}
