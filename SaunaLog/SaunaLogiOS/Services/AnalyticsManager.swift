import Foundation
import PostHog

/// Privacy-first product analytics for the iPhone app.
/// Events are anonymous and deliberately contain no HealthKit data, session details,
/// purchase receipts, account identifiers, or session replay.
@MainActor
final class AnalyticsManager {
    static let shared = AnalyticsManager()

    private var isConfigured = false

    func start() {
        guard !isConfigured else { return }
        guard let token = Bundle.main.object(forInfoDictionaryKey: "POSTHOG_PROJECT_TOKEN") as? String,
              !token.isEmpty,
              let host = Bundle.main.object(forInfoDictionaryKey: "POSTHOG_HOST") as? String,
              !host.isEmpty
        else { return }

        let config = PostHogConfig(projectToken: token, host: host)
        config.captureApplicationLifecycleEvents = true
        config.sessionReplay = false
        config.personProfiles = .identifiedOnly
        PostHogSDK.shared.setup(config)
        isConfigured = true
    }

    func capture(_ event: String, properties: [String: Any] = [:]) {
        guard isConfigured else { return }
        PostHogSDK.shared.capture(event, properties: properties)
    }
}
