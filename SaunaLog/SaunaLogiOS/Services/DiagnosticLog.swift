import Foundation

/// A bounded, synchronous breadcrumb log. Callers supply event descriptions,
/// never session payloads, receipts, device identifiers, or health values.
nonisolated final class DiagnosticLog: @unchecked Sendable {
    static let shared = DiagnosticLog()
    private let lock = NSLock()
    let directory: URL
    private let logURL: URL
    private let previousURL: URL
    private let maximumBytes = 128 * 1024

    init(directory: URL? = nil) {
        self.directory = directory ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("SaunaLogDiagnostics", isDirectory: true)
        logURL = self.directory.appendingPathComponent("events.log")
        previousURL = self.directory.appendingPathComponent("previous-events.log")
        try? FileManager.default.createDirectory(at: self.directory, withIntermediateDirectories: true)
    }

    func record(_ event: String) {
        lock.lock()
        defer { lock.unlock() }
        let line = "\(Date.now.ISO8601Format()) \(String(event.prefix(1024)).replacingOccurrences(of: "\n", with: " "))\n"
        guard let data = line.data(using: .utf8) else { return }
        do {
            let attributes = try? FileManager.default.attributesOfItem(atPath: logURL.path)
            let size = (attributes?[.size] as? NSNumber)?.intValue ?? 0
            if size + data.count > maximumBytes {
                if FileManager.default.fileExists(atPath: previousURL.path) { try FileManager.default.removeItem(at: previousURL) }
                try FileManager.default.moveItem(at: logURL, to: previousURL)
            }
            if !FileManager.default.fileExists(atPath: logURL.path) {
                try data.write(to: logURL, options: .atomic)
            } else {
                let handle = try FileHandle(forWritingTo: logURL)
                defer { try? handle.close() }
                try handle.seekToEnd()
                try handle.write(contentsOf: data)
            }
        } catch {
            // Logging must never make launching or connection fail.
        }
    }

    func saveDiagnostic(_ data: Data) {
        guard data.count <= 2 * 1024 * 1024 else { return }
        lock.lock()
        defer { lock.unlock() }
        // Apple can replay previous payloads. Avoid saving the same one twice.
        let files = diagnosticFiles()
        guard !files.contains(where: { (try? Data(contentsOf: $0)) == data }) else { return }
        let url = directory.appendingPathComponent("apple-\(Date.now.timeIntervalSince1970)-\(UUID().uuidString).json")
        try? data.write(to: url, options: .atomic)
        for old in diagnosticFiles().dropFirst(5) { try? FileManager.default.removeItem(at: old) }
    }

    func exportReport(metadata: String) throws -> URL {
        lock.lock()
        defer { lock.unlock() }
        var report = "Sauna Log diagnostic report\n\(metadata)\nGenerated: \(Date.now.ISO8601Format())\n"
        report += "\nEvent log contains app and connection events, not health/session payloads.\n"
        for url in [previousURL, logURL] {
            if let text = try? String(contentsOf: url, encoding: .utf8) { report += "\n--- \(url.lastPathComponent) ---\n\(text)" }
        }
        let diagnostics = diagnosticFiles()
        if diagnostics.isEmpty {
            report += "\nNo Apple crash diagnostics have been delivered yet. This does not prove that no crash occurred.\n"
        }
        for url in diagnostics {
            if let text = try? String(contentsOf: url, encoding: .utf8) { report += "\n--- Apple diagnostic ---\n\(text)\n" }
        }
        let exportDirectory = FileManager.default.temporaryDirectory.appendingPathComponent("SaunaLogSharedDiagnostics", isDirectory: true)
        try FileManager.default.createDirectory(at: exportDirectory, withIntermediateDirectories: true)
        // Keep prior attachments valid while Mail or the share sheet is using them.
        let old = (try? FileManager.default.contentsOfDirectory(at: exportDirectory, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        for file in old where ((try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast) < Date.now.addingTimeInterval(-7 * 86400) {
            try? FileManager.default.removeItem(at: file)
        }
        let url = exportDirectory.appendingPathComponent("SaunaLog-diagnostics-\(UUID().uuidString.prefix(8)).txt")
        try report.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    private func diagnosticFiles() -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.lastPathComponent.hasPrefix("apple-") && $0.pathExtension == "json" }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
    }
}
