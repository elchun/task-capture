import ARKit
import RoomPlan
import SwiftUI

/// Step 2: scan the room with RoomPlan on the session's shared ARSession. When the scan is
/// processed we export room.usdz and room.json, save the ARKit world map, and keep the ARSession
/// running so the takes that follow are recorded in this room's coordinate frame.
struct RoomStepView: View {
    @ObservedObject var controller: SessionController
    @StateObject private var scan = RoomScanModel()

    var body: some View {
        ZStack {
            RoomCaptureContainer(arSession: controller.arSession, model: scan)
                .ignoresSafeArea()
            VStack {
                Spacer()
                VStack(spacing: 10) {
                    Text(scan.instruction)
                        .font(.callout)
                        .multilineTextAlignment(.center)
                        .padding(10)
                        .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 10))
                        .foregroundStyle(.white)
                    switch scan.phase {
                    case .scanning:
                        Button("Done scanning") { scan.stop() }
                            .buttonStyle(.borderedProminent).controlSize(.large)
                    case .processing, .saving:
                        ProgressView().tint(.white)
                    case .reviewing(let room):
                        Button("Save room and continue") {
                            Task { await save(room) }
                        }
                        .buttonStyle(.borderedProminent).controlSize(.large)
                    case .failed:
                        Button("Scan again") { scan.restart() }
                            .buttonStyle(.borderedProminent).controlSize(.large)
                    }
                }
                .padding(.bottom, 30)
            }
        }
    }

    @MainActor
    private func save(_ room: CapturedRoom) async {
        scan.phase = .saving
        do {
            let paths = controller.paths
            try FileManager.default.createDirectory(at: paths.roomDir, withIntermediateDirectories: true)
            try room.export(to: paths.roomUSDZ, exportOptions: .parametric)
            // Plain encoder: RoomPlan's own key names, so CapturedRoom can decode it again.
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            let json = try encoder.encode(room)
            try json.write(to: paths.roomJSON, options: .atomic)
            try await controller.saveWorldMap()
            controller.roomFrameIsLive = true
            controller.update { manifest in
                manifest.room = RoomEntry(
                    usdz: paths.relative(paths.roomUSDZ),
                    json: paths.relative(paths.roomJSON),
                    worldMap: paths.relative(paths.worldMap)
                )
                manifest.stage = .takes
            }
        } catch {
            scan.phase = .failed
            scan.instruction = "Saving the room failed: \(error.localizedDescription)"
        }
    }
}

@MainActor
final class RoomScanModel: ObservableObject {
    enum Phase {
        case scanning, processing
        case reviewing(CapturedRoom)
        case saving, failed
    }

    @Published var phase: Phase = .scanning
    @Published var instruction = "Walk around the room slowly. Point the camera at every wall, the floor and the furniture."
    weak var view: RoomCaptureView?

    func stop() {
        phase = .processing
        instruction = "Processing the room…"
        // Keep the ARSession running: the takes reuse its world frame.
        view?.captureSession.stop(pauseARSession: false)
    }

    func restart() {
        phase = .scanning
        instruction = "Walk around the room slowly. Point the camera at every wall, the floor and the furniture."
        view?.captureSession.run(configuration: RoomCaptureSession.Configuration())
    }

    func presented(_ room: CapturedRoom?, error: Error?) {
        if let room, error == nil {
            phase = .reviewing(room)
            instruction = "Check the model, then save it."
        } else {
            phase = .failed
            instruction = "RoomPlan could not process the scan: \(error?.localizedDescription ?? "unknown error")"
        }
    }
}

private struct RoomCaptureContainer: UIViewRepresentable {
    let arSession: ARSession
    let model: RoomScanModel

    func makeCoordinator() -> RoomCaptureCoordinator {
        RoomCaptureCoordinator(model: model)
    }

    func makeUIView(context: Context) -> RoomCaptureView {
        let view = RoomCaptureView(frame: .zero, arSession: arSession)
        view.delegate = context.coordinator
        model.view = view
        view.captureSession.run(configuration: RoomCaptureSession.Configuration())
        return view
    }

    func updateUIView(_ uiView: RoomCaptureView, context: Context) {}
}

/// RoomCaptureViewDelegate inherits NSCoding, so the coordinator has to provide the coder
/// initializers even though it is never archived.
final class RoomCaptureCoordinator: NSObject, RoomCaptureViewDelegate {
    private weak var model: RoomScanModel?

    init(model: RoomScanModel) {
        self.model = model
        super.init()
    }

    required init?(coder: NSCoder) { return nil }
    func encode(with coder: NSCoder) {}

    func captureView(shouldPresent roomDataForProcessing: CapturedRoomData, error: Error?) -> Bool {
        true
    }

    func captureView(didPresent processedResult: CapturedRoom, error: Error?) {
        Task { @MainActor in
            self.model?.presented(processedResult, error: error)
        }
    }
}
