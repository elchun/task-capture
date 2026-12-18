import SwiftUI

/// The one capture path: objects → room → takes → finished. The stage is stored in session.json,
/// so a session reopened later resumes where it stopped.
struct SessionFlowView: View {
    @StateObject private var controller: SessionController
    @Environment(\.dismiss) private var dismiss

    init(manifest: SessionManifest) {
        _controller = StateObject(wrappedValue: SessionController(manifest: manifest))
    }

    var body: some View {
        NavigationStack {
            Group {
                switch controller.manifest.stage {
                case .objects: ObjectsStepView(controller: controller)
                case .room: RoomStepView(controller: controller)
                case .takes: TakesStepView(controller: controller)
                case .finished: SessionSummaryView(controller: controller)
                }
            }
            .navigationTitle(controller.manifest.stage.label)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
            .alert("Error", isPresented: Binding(get: { controller.error != nil }, set: { if !$0 { controller.error = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(controller.error ?? "") }
        }
    }
}
