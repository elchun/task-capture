import ARKit
import SceneKit
import SwiftUI

/// Step 3: record task takes. One person films while another does the task, or the operator
/// holds the phone in one hand and does the task with the other. Each take needs a short
/// description of the task.
struct TakesStepView: View {
    @ObservedObject var controller: SessionController
    @StateObject private var recorder: TakeRecorder
    @State private var taskDescription = ""
    @FocusState private var descriptionFocused: Bool

    init(controller: SessionController) {
        self.controller = controller
        _recorder = StateObject(wrappedValue: TakeRecorder(controller: controller))
    }

    private var trimmed: String { taskDescription.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(spacing: 0) {
            ZStack(alignment: .top) {
                CameraPreview(session: controller.arSession)
                    .ignoresSafeArea(edges: .top)
                VStack(spacing: 6) {
                    statusPill(recorder.tracking, color: recorder.trackingIsNormal ? .green : .orange)
                    if let warning = recorder.thermalWarning { statusPill(warning, color: .red) }
                    if recorder.isRecording {
                        statusPill(String(format: "● REC %02d:%02d", Int(recorder.elapsed) / 60, Int(recorder.elapsed) % 60),
                                   color: .red)
                    }
                }
                .padding(.top, 8)
            }
            controls
        }
        .onAppear { recorder.activate() }
        .onDisappear { recorder.deactivate() }
        .alert("Recording", isPresented: Binding(get: { recorder.error != nil }, set: { if !$0 { recorder.error = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(recorder.error ?? "")
        }
    }

    private var controls: some View {
        VStack(spacing: 12) {
            TextField("What is the task? e.g. put the red mug in the sink", text: $taskDescription, axis: .vertical)
                .lineLimit(1...3)
                .textFieldStyle(.roundedBorder)
                .focused($descriptionFocused)
                .disabled(recorder.isRecording || recorder.isFinishing)
            HStack(spacing: 16) {
                Text("\(controller.manifest.takes.count) takes").font(.callout).foregroundStyle(.secondary)
                Spacer()
                recordButton
                Spacer()
                Button("Finish") { controller.advance(to: .finished) }
                    .disabled(controller.manifest.takes.isEmpty || recorder.isRecording || recorder.isFinishing)
            }
        }
        .padding()
        .background(.bar)
    }

    @ViewBuilder
    private var recordButton: some View {
        if recorder.isFinishing {
            ProgressView().frame(width: 72, height: 72)
        } else {
            Button {
                descriptionFocused = false
                if recorder.isRecording { recorder.stop() } else { recorder.start(description: trimmed) }
            } label: {
                ZStack {
                    Circle().stroke(.white, lineWidth: 4).frame(width: 72, height: 72)
                    if recorder.isRecording {
                        RoundedRectangle(cornerRadius: 6).fill(.red).frame(width: 30, height: 30)
                    } else {
                        Circle().fill(.red).frame(width: 58, height: 58)
                    }
                }
            }
            .disabled(!recorder.isRecording && (trimmed.isEmpty || !recorder.trackingIsNormal))
            .opacity(!recorder.isRecording && (trimmed.isEmpty || !recorder.trackingIsNormal) ? 0.4 : 1)
        }
    }

    private func statusPill(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(color.opacity(0.85), in: Capsule())
            .foregroundStyle(.white)
    }
}

/// Live camera feed of the shared ARSession. ARSCNView only renders; the TakeRecorder stays the
/// session's delegate.
private struct CameraPreview: UIViewRepresentable {
    let session: ARSession

    func makeUIView(context: Context) -> ARSCNView {
        let view = ARSCNView(frame: .zero)
        view.session = session
        view.automaticallyUpdatesLighting = false
        view.rendersCameraGrain = false
        return view
    }

    func updateUIView(_ uiView: ARSCNView, context: Context) {}
}
