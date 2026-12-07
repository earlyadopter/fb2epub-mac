import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    let queue: ConversionQueue
    @State private var isTargeted = false

    var body: some View {
        VStack(spacing: 10) {
            dropZone
            if !queue.rows.isEmpty {
                results
            }
        }
        .padding(12)
    }

    private var dropZone: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 12)
                .fill(isTargeted ? Color.accentColor.opacity(0.12) : Color.clear)
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(isTargeted ? Color.accentColor : Color.secondary.opacity(0.6),
                              style: StrokeStyle(lineWidth: 2, dash: [7, 5]))
            if queue.rows.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "books.vertical")
                        .font(.system(size: 30, weight: .light))
                        .foregroundStyle(.secondary)
                    Text("Drop .fb2 files or folders here")
                        .font(.headline)
                    Text("EPUBs are saved next to the originals, subfolders included")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Button("Choose Files…", action: chooseFiles)
                        .padding(.top, 4)
                }
                .padding()
            } else {
                // Compact once there are results, so the list gets the space.
                HStack(spacing: 12) {
                    Text("Drop more .fb2 files or folders")
                        .font(.headline)
                    Button("Choose Files…", action: chooseFiles)
                }
                .padding()
            }
        }
        .frame(minHeight: queue.rows.isEmpty ? 200 : 64, maxHeight: queue.rows.isEmpty ? .infinity : 64)
        .onDrop(of: [.fileURL], isTargeted: $isTargeted) { providers in
            for provider in providers {
                _ = provider.loadObject(ofClass: URL.self) { url, _ in
                    guard let url else { return }
                    Task { @MainActor in ConversionQueue.shared.enqueue([url]) }
                }
            }
            return true
        }
        .accessibilityLabel("Drop zone for FB2 files")
    }

    private var results: some View {
        VStack(spacing: 6) {
            List(queue.rows) { row in
                RowView(row: row)
                    .contentShape(Rectangle())
                    .onTapGesture { reveal(row) }
                    .help(row.warnings.isEmpty ? row.detail : row.warnings.joined(separator: "\n"))
            }
            .listStyle(.inset(alternatesRowBackgrounds: true))
            HStack {
                Text(queue.summary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Clear") { queue.clearFinished() }
                    .controlSize(.small)
                    .disabled(queue.isBusy)
            }
        }
    }

    private func reveal(_ row: ConversionQueue.Row) {
        if let output = row.output, FileManager.default.fileExists(atPath: output.path(percentEncoded: false)) {
            NSWorkspace.shared.activateFileViewerSelecting([output])
        } else {
            NSWorkspace.shared.activateFileViewerSelecting([row.input])
        }
    }

    private func chooseFiles() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.prompt = "Convert"
        panel.message = "Choose .fb2 files, or folders to search (subfolders included)"
        var types: [UTType] = [.zip, .folder]
        if let fb2 = UTType(filenameExtension: "fb2") { types.insert(fb2, at: 0) }
        panel.allowedContentTypes = types
        if panel.runModal() == .OK { queue.enqueue(panel.urls) }
    }
}

private struct RowView: View {
    let row: ConversionQueue.Row

    var body: some View {
        HStack(spacing: 8) {
            icon.frame(width: 18)
            VStack(alignment: .leading, spacing: 1) {
                Text(row.input.lastPathComponent)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(row.detail)
                    .font(.caption)
                    .foregroundStyle(row.status == .failed ? Color.red : Color.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
        }
        .padding(.vertical, 1)
    }

    @ViewBuilder private var icon: some View {
        switch row.status {
        case .pending: Image(systemName: "clock").foregroundStyle(.secondary)
        case .working: ProgressView().controlSize(.small)
        case .done: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        case .warning: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow)
        case .failed: Image(systemName: "xmark.octagon.fill").foregroundStyle(.red)
        case .skipped: Image(systemName: "minus.circle").foregroundStyle(.secondary)
        }
    }
}
