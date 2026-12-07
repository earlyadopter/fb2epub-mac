import AppKit
import FB2Core
import Observation

/// Converts dropped files in the background, a few at a time, and keeps one row per file.
@MainActor
@Observable
final class ConversionQueue {
    static let shared = ConversionQueue()

    enum Status: Sendable { case pending, working, done, warning, failed, skipped }

    struct Row: Identifiable {
        let id = UUID()
        let input: URL
        var output: URL?
        var status: Status
        var detail: String
        var warnings: [String] = []
    }

    private enum Outcome: Sendable {
        case converted(URL, [String])
        case failed(String)
    }

    private(set) var rows: [Row] = []
    private var running = 0
    private var batchStarted: Date?
    private let maxConcurrent = max(1, ProcessInfo.processInfo.activeProcessorCount)

    var isBusy: Bool { running > 0 || rows.contains { $0.status == .pending } }

    var summary: String {
        let done = rows.filter { $0.status == .done || $0.status == .warning }.count
        let failed = rows.filter { $0.status == .failed }.count
        var parts = ["\(done) converted"]
        if failed > 0 { parts.append("\(failed) failed") }
        if isBusy { parts.append("\(rows.filter { $0.status == .pending || $0.status == .working }.count) to go") }
        return parts.joined(separator: " · ")
    }

    func enqueue(_ urls: [URL]) {
        for url in FB2Converter.collectInputs(urls) {
            if FB2Converter.isCandidate(url) {
                rows.append(Row(input: url, status: .pending, detail: "Waiting…"))
            } else {
                rows.append(Row(input: url, status: .skipped, detail: "Skipped: not an FB2 file"))
            }
        }
        pump()
    }

    func clearFinished() {
        rows.removeAll { $0.status != .pending && $0.status != .working }
    }

    private func pump() {
        if batchStarted == nil, rows.contains(where: { $0.status == .pending }) { batchStarted = Date() }
        while running < maxConcurrent, let index = rows.firstIndex(where: { $0.status == .pending }) {
            rows[index].status = .working
            rows[index].detail = "Converting…"
            let id = rows[index].id
            let input = rows[index].input
            running += 1
            Task {
                let outcome = await Task.detached(priority: .userInitiated) { Self.convert(input) }.value
                self.finish(id, outcome)
            }
        }
        if running == 0, let started = batchStarted {
            batchStarted = nil
            // Long batch finished while the user was elsewhere: bounce the Dock icon once.
            if Date().timeIntervalSince(started) > 5, !NSApp.isActive {
                NSApp.requestUserAttention(.informationalRequest)
            }
        }
    }

    private nonisolated static func convert(_ input: URL) -> Outcome {
        do {
            let result = try FB2Converter.convert(input: input)
            return .converted(result.output, result.warnings)
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    private func finish(_ id: UUID, _ outcome: Outcome) {
        running -= 1
        if let index = rows.firstIndex(where: { $0.id == id }) {
            switch outcome {
            case .converted(let output, let warnings):
                rows[index].output = output
                rows[index].warnings = warnings
                if warnings.isEmpty {
                    rows[index].status = .done
                    rows[index].detail = "→ \(output.lastPathComponent)"
                } else {
                    rows[index].status = .warning
                    rows[index].detail = warnings[0] + (warnings.count > 1 ? " (+\(warnings.count - 1) more)" : "")
                }
            case .failed(let message):
                rows[index].status = .failed
                rows[index].detail = message
            }
        }
        pump()
    }
}
