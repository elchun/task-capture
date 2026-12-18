import SwiftUI
import UIKit

/// Finished session: what was captured, and export as a zip through the share sheet
/// (AirDrop, Files, …). The folder is also visible in Finder under the app's files.
struct SessionSummaryView: View {
    @ObservedObject var controller: SessionController
    @State private var archive: URL?
    @State private var exporting = false
    @State private var error: String?

    var body: some View {
        List {
            Section("Objects") {
                ForEach(controller.manifest.objects) { Text($0.name) }
            }
            Section("Room") {
                Text(controller.manifest.room == nil ? "Missing" : "room.usdz, room.json, world map")
            }
            Section("Takes") {
                ForEach(controller.manifest.takes) { take in
                    VStack(alignment: .leading) {
                        Text(take.description)
                        Text(String(format: "%@ · %.0f s · %d frames · %d dropped · %d limited tracking",
                                    take.id, take.duration, take.frameCount, take.droppedFrames, take.limitedTrackingFrames))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            Section {
                Button {
                    Task { await export() }
                } label: {
                    if exporting { ProgressView() } else { Label("Export session (.zip)", systemImage: "square.and.arrow.up") }
                }
                .disabled(exporting)
                Button("Record more takes") { controller.advance(to: .takes) }
            }
        }
        .sheet(item: Binding(get: { archive.map(ArchiveItem.init) }, set: { archive = $0?.url })) { item in
            ShareSheet(items: [item.url]) {
                try? FileManager.default.removeItem(at: item.url)
                archive = nil
            }
        }
        .alert("Export failed", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(error ?? "") }
    }

    @MainActor
    private func export() async {
        exporting = true
        defer { exporting = false }
        let source = controller.paths.root
        do {
            archive = try await Task.detached { try Self.zip(source) }.value
        } catch {
            self.error = error.localizedDescription
        }
    }

    /// NSFileCoordinator's `.forUploading` produces a zip of a directory without any dependency.
    nonisolated static func zip(_ directory: URL) throws -> URL {
        let destination = FileManager.default.temporaryDirectory.appendingPathComponent("\(directory.lastPathComponent).zip")
        try? FileManager.default.removeItem(at: destination)
        var coordinatorError: NSError?
        var copyError: Error?
        NSFileCoordinator().coordinate(readingItemAt: directory, options: [.forUploading], error: &coordinatorError) { zipped in
            do { try FileManager.default.copyItem(at: zipped, to: destination) } catch { copyError = error }
        }
        if let error = coordinatorError ?? copyError { throw error }
        return destination
    }
}

private struct ArchiveItem: Identifiable {
    let url: URL
    var id: URL { url }
}

private struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    let onComplete: () -> Void

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: items, applicationActivities: nil)
        controller.completionWithItemsHandler = { _, _, _, _ in onComplete() }
        return controller
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
