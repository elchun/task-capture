import ARKit
import RoomPlan
import SwiftUI

@main
struct TaskCaptureApp: App {
    var body: some Scene {
        WindowGroup {
            if DeviceSupport.missing.isEmpty {
                SessionListView()
            } else {
                UnsupportedView(missing: DeviceSupport.missing)
            }
        }
    }
}

/// Every step needs LiDAR: Object Capture, RoomPlan and ARKit scene depth. All LiDAR iPhones
/// (iPhone 12 Pro and later Pro models) have all three.
@MainActor
enum DeviceSupport {
    static var missing: [String] {
        var missing: [String] = []
        if !ARWorldTrackingConfiguration.supportsFrameSemantics(.sceneDepth) { missing.append("ARKit scene depth (LiDAR)") }
        if !RoomCaptureSession.isSupported { missing.append("RoomPlan") }
        if !ObjectScanModel.isSupported { missing.append("Object Capture") }
        return missing
    }
}

private struct UnsupportedView: View {
    let missing: [String]
    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle").font(.largeTitle)
            Text("This device can't run Task Capture").font(.headline)
            Text("Missing: \(missing.joined(separator: ", ")). Use an iPhone with LiDAR (iPhone 12 Pro or later Pro model).")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
        }
        .padding()
    }
}
