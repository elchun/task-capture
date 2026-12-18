//
//  IMUEncoder.swift
//  Adapted from Stray Scanner (Kenneth Blomqvist, MIT).
//
//  imu.csv: raw accelerometer (m/s^2) and gyroscope (rad/s) samples. Timestamps share ARKit's
//  clock (seconds since boot), so they line up with odometry.csv.
//

import Foundation
import simd

final class IMUEncoder {
    static let header = "timestamp, a_x, a_y, a_z, alpha_x, alpha_y, alpha_z\n"
    private let fileHandle: FileHandle
    let path: URL

    init(url: URL) throws {
        self.path = url
        try IMUEncoder.header.write(to: url, atomically: true, encoding: .utf8)
        self.fileHandle = try FileHandle(forWritingTo: url)
        try fileHandle.seekToEnd()
    }

    func add(timestamp: Double, linear: simd_double3, angular: simd_double3) {
        let line = "\(timestamp), \(linear.x), \(linear.y), \(linear.z), \(angular.x), \(angular.y), \(angular.z)\n"
        fileHandle.write(line.data(using: .utf8)!)
    }

    func done() {
        try? fileHandle.close()
    }
}
