import RealityKit
import SwiftUI

/// Full-screen Object Capture flow for one object: detect → three capture passes → on-device
/// reconstruction. Calls `onDone` with the saved entry, or nil if the user backs out.
struct ObjectScanView: View {
    @StateObject private var model: ObjectScanModel
    let onDone: (ObjectEntry?) -> Void

    init(name: String, paths: SessionPaths, onDone: @escaping (ObjectEntry?) -> Void) {
        _model = StateObject(wrappedValue: ObjectScanModel(name: name, paths: paths))
        self.onDone = onDone
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            switch model.phase {
            case .capturing:
                if let session = model.session {
                    ObjectCaptureView(session: session)
                        .ignoresSafeArea()
                } else {
                    ProgressView().tint(.white)
                }
                VStack {
                    header
                    Spacer()
                    captureControls
                }
                .padding()
            case .reconstructing(let fraction):
                VStack(spacing: 16) {
                    Text("Building 3D model of \(model.name)").font(.headline)
                    ProgressView(value: fraction).frame(width: 240)
                    Text("Keep the app open. This takes a few minutes.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                .foregroundStyle(.white)
            case .done(let entry):
                VStack(spacing: 16) {
                    Image(systemName: "checkmark.circle.fill").font(.system(size: 56)).foregroundStyle(.green)
                    Text("\(entry.name) scanned (\(entry.imageCount) images)").foregroundStyle(.white)
                    Button("Continue") { onDone(entry) }.buttonStyle(.borderedProminent)
                }
            case .failed(let message):
                VStack(spacing: 16) {
                    Text(message).foregroundStyle(.white).multilineTextAlignment(.center)
                    Button("Try again") { model.start() }.buttonStyle(.borderedProminent)
                    Button("Back") { onDone(nil) }.foregroundStyle(.white)
                }
                .padding()
            }
        }
        .onAppear { model.start() }
    }

    private var header: some View {
        HStack {
            Button("Cancel") {
                model.cancel()
                onDone(nil)
            }
            Spacer()
            Text("\(model.name) · pass \(model.pass)/\(ObjectScanModel.passes)")
                .font(.headline)
            Spacer()
        }
        .foregroundStyle(.white)
    }

    @ViewBuilder
    private var captureControls: some View {
        VStack(spacing: 10) {
            Text(instruction)
                .font(.callout)
                .multilineTextAlignment(.center)
                .foregroundStyle(.white)
                .padding(10)
                .background(.black.opacity(0.5), in: RoundedRectangle(cornerRadius: 10))
            switch model.step {
            case .ready:
                primary("Detect object") { model.startDetecting() }
            case .detecting:
                HStack {
                    Button("Reset box") { model.resetDetection() }.buttonStyle(.bordered).tint(.white)
                    primary("Start capture") { model.startCapturing() }
                }
            case .capturing:
                if model.passComplete {
                    primary(model.pass < ObjectScanModel.passes ? "Start pass \(model.pass + 1)" : "Finish") {
                        model.nextPassOrFinish()
                    }
                }
            case .starting, .finishing, .completed:
                ProgressView().tint(.white)
            case .failed:
                EmptyView()
            }
        }
    }

    private var instruction: String {
        switch model.step {
        case .starting: return "Starting camera…"
        case .ready: return "Put the object on a plain surface with space around it, then point at it."
        case .detecting: return "Adjust the box so it tightly fits the object."
        case .capturing:
            if model.passComplete {
                return model.pass < ObjectScanModel.passes
                    ? "Pass \(model.pass) done. Next, circle the object again from a \(model.pass == 1 ? "lower" : "higher") angle."
                    : "All passes done."
            }
            return "Walk slowly all the way around the object."
        case .finishing, .completed: return "Saving images…"
        case .failed(let message): return message
        }
    }

    private func primary(_ title: String, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
    }
}
