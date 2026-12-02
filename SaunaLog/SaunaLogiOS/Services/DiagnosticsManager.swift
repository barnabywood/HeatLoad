import Foundation
import MetricKit
import UIKit

/// MetricKit reports are saved locally; sharing is always initiated by the user.
nonisolated final class DiagnosticsManager: NSObject, MXMetricManagerSubscriber, @unchecked Sendable {
    static let shared = DiagnosticsManager()
    private let startLock = NSLock()
    private var started = false

    func start() {
        startLock.lock()
        defer { startLock.unlock() }
        guard !started else { return }
        started = true
        DiagnosticLog.shared.record("Application launch started; build \(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "unknown")")
        MXMetricManager.shared.add(self)
        for payload in MXMetricManager.shared.pastDiagnosticPayloads {
            DiagnosticLog.shared.saveDiagnostic(payload.jsonRepresentation())
        }
    }

    func didReceive(_ payloads: [MXDiagnosticPayload]) {
        for payload in payloads { DiagnosticLog.shared.saveDiagnostic(payload.jsonRepresentation()) }
        DiagnosticLog.shared.record("Apple diagnostic payload received")
    }

    @MainActor func makeReport() throws -> URL {
        let app = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "unknown"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "unknown"
        DiagnosticLog.shared.record("User prepared diagnostic report")
        return try DiagnosticLog.shared.exportReport(metadata: "Version: \(app) (\(build))\niOS: \(UIDevice.current.systemVersion)\nDevice type: \(UIDevice.current.model)")
    }
}
