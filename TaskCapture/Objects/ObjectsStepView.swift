import SwiftUI

/// Step 1: scan every object the task will touch. At least one object is required.
struct ObjectsStepView: View {
    @ObservedObject var controller: SessionController
    @State private var newName = ""
    @State private var scanning: String?

    private var trimmedName: String { newName.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var nameTaken: Bool { controller.manifest.objects.contains { $0.slug == Slug.make(trimmedName) } }

    var body: some View {
        List {
            Section {
                Text("Scan each object the task will move. Place it on a plain surface with room to walk around it.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Section("Objects") {
                ForEach(controller.manifest.objects) { object in
                    HStack {
                        Image(systemName: "cube.fill").foregroundStyle(.tint)
                        Text(object.name)
                        Spacer()
                        Text("\(object.imageCount) images").font(.caption).foregroundStyle(.secondary)
                    }
                }
                .onDelete { offsets in
                    let removed = offsets.map { controller.manifest.objects[$0] }
                    for object in removed {
                        try? FileManager.default.removeItem(at: controller.paths.objectDir(object.slug))
                    }
                    controller.update { $0.objects.remove(atOffsets: offsets) }
                }
                HStack {
                    TextField("Object name, e.g. red mug", text: $newName)
                        .textInputAutocapitalization(.never)
                        .submitLabel(.done)
                    Button("Scan") { scanning = trimmedName }
                        .disabled(trimmedName.isEmpty || nameTaken)
                }
                if nameTaken {
                    Text("An object with that name is already scanned.").font(.caption).foregroundStyle(.red)
                }
            }
            Section {
                Button {
                    controller.advance(to: .room)
                } label: {
                    Label("Continue to room scan", systemImage: "arrow.right.circle.fill")
                }
                .disabled(controller.manifest.objects.isEmpty)
            }
        }
        .fullScreenCover(item: Binding(
            get: { scanning.map(ScanRequest.init) },
            set: { scanning = $0?.name }
        )) { request in
            ObjectScanView(name: request.name, paths: controller.paths) { entry in
                if let entry {
                    controller.update { manifest in
                        manifest.objects.removeAll { $0.slug == entry.slug }
                        manifest.objects.append(entry)
                    }
                    newName = ""
                }
                scanning = nil
            }
        }
    }
}

private struct ScanRequest: Identifiable {
    let name: String
    var id: String { name }
}
