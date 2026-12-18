import SwiftUI

struct SessionListView: View {
    @StateObject private var store = SessionStore()
    @State private var open: SessionManifest?
    @State private var error: String?

    var body: some View {
        NavigationStack {
            List {
                if store.sessions.isEmpty {
                    Text("Each session: scan the objects, scan the room, then record the task.")
                        .foregroundStyle(.secondary)
                }
                ForEach(store.sessions, id: \.id) { session in
                    Button { open = session } label: { SessionRow(session: session) }
                        .foregroundStyle(.primary)
                }
                .onDelete { offsets in
                    offsets.map { store.sessions[$0] }.forEach(store.delete)
                }
            }
            .navigationTitle("Task Capture")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        do { open = try store.create() } catch { self.error = error.localizedDescription }
                    } label: {
                        Label("New session", systemImage: "plus")
                    }
                }
            }
            .onAppear { store.reload() }
            .fullScreenCover(item: $open, onDismiss: { store.reload() }) { manifest in
                SessionFlowView(manifest: manifest)
            }
            .alert("Error", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(error ?? "") }
        }
    }
}

extension SessionManifest: Identifiable {}

private struct SessionRow: View {
    let session: SessionManifest

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(session.createdAt.formatted(date: .abbreviated, time: .shortened)).font(.headline)
            Text("\(session.objects.count) objects · \(session.room == nil ? "no room" : "room") · \(session.takes.count) takes")
                .font(.caption).foregroundStyle(.secondary)
            Text(session.stage.label).font(.caption2).foregroundStyle(session.stage == .finished ? .green : .orange)
        }
    }
}

extension SessionManifest.Stage {
    var label: String {
        switch self {
        case .objects: return "Step 1 of 3: scan objects"
        case .room: return "Step 2 of 3: scan room"
        case .takes: return "Step 3 of 3: record takes"
        case .finished: return "Finished"
        }
    }
}
