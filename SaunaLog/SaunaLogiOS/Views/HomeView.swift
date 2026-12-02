import SwiftUI
import Charts
import StoreKit
import UIKit
import WatchConnectivity

private struct TimerEditAlertModifier: ViewModifier {
    @Binding var isPresented: Bool
    @Binding var input: String
    let onSave: () -> Void

    func body(content: Content) -> some View {
        content.alert(L10n.string("timer.edit.alert_title"), isPresented: $isPresented) {
            TextField(L10n.string("timer.edit.minutes_placeholder"), text: $input)
                .keyboardType(.numberPad)

            Button(L10n.string("actions.save"), action: onSave)
            Button(L10n.string("actions.cancel"), role: .cancel) {}
        } message: {
            Text(verbatim: L10n.string("timer.edit.message"))
        }
    }
}

private struct RouteNotificationModifier: ViewModifier {
    let onRoute: (SaunaLogLocalNotificationManager.Route) -> Void

    func body(content: Content) -> some View {
        content.onReceive(
            NotificationCenter.default.publisher(
                for: SaunaLogLocalNotificationManager.routeNotificationName
            )
        ) { notification in
            guard let route = notification.object as? SaunaLogLocalNotificationManager.Route else { return }
            onRoute(route)
        }
    }
}

struct HomeView: View {
    @Environment(\.requestReview) private var requestReview
    @Environment(\.openURL) private var openURL

    @EnvironmentObject private var trial: TrialManager
    @EnvironmentObject private var purchase: PurchaseManager
    @EnvironmentObject private var store: SessionStore
    @StateObject private var health = HealthKitManager()

    @ObservedObject private var watchSync = WatchSyncManager.shared
    @ObservedObject private var garmin = GarminCompanionManager.shared

    @State private var editingPresetIndex: Int?
    @State private var editingMinutesInput = ""
    @State private var showingSupport = false
    @State private var diagnosticReport: DiagnosticReport?
    @State private var diagnosticError: String?
    @State private var showingInsights = false
    @State private var selectedInsightScale: InsightScale = .month
    @State private var selectedInsightOffset = 0
    @State private var pendingDeletionSession: HeatSession?
    @State private var showingDeleteConfirmation = false
    @State private var deleteConfirmationMessage = ""
    @State private var deleteFailureMessage: String?
    @State private var hasCountedLaunch = false
    @AppStorage("ios.launchCount") private var launchCount = 0
    @AppStorage(SaunaLogLocalNotificationManager.monthlyInsightsEnabledKey) private var monthlyInsightsNotificationsEnabled = true

    private let appReviewURL = URL(string: "itms-apps://itunes.apple.com/app/viewContentsUserReviews/id6759159351?action=write-review")!

    private var privacyPolicyURL: URL {
        URL(string: L10n.string("support.privacy_policy_url"))
            ?? URL(string: "https://barnabywood.github.io/HeatLoad/privacy-policy.html")!
    }

    private let websiteURL = URL(string: "https://saunalogapp.com")!

    private var contactURL: URL {
        mailURL(subjectKey: "support.email.subject")
    }

    private var featureRequestURL: URL {
        mailURL(subjectKey: "support.feature_request.subject")
    }

    private var watchReady: Bool {
        watchSync.isWatchReady
    }

    private var deviceReady: Bool {
        watchReady || (garmin.hasSelectedDevice && garmin.isAppInstalled)
    }

    private var deleteFailureAlertPresented: Binding<Bool> {
        Binding(
            get: { deleteFailureMessage != nil },
            set: { isPresented in
                if !isPresented {
                    deleteFailureMessage = nil
                }
            }
        )
    }

    private var deleteFailureAlertText: String {
        deleteFailureMessage ?? ""
    }

    private var editingAlertPresented: Binding<Bool> {
        Binding(
            get: { editingPresetIndex != nil },
            set: { isPresented in
                if !isPresented {
                    editingPresetIndex = nil
                }
            }
        )
    }

    private var rootPage: AnyView {
        if showingSupport {
            return AnyView(supportPage)
        } else if showingInsights {
            return AnyView(insightsPage)
        } else {
            return AnyView(mainPage)
        }
    }

    var body: some View {
        configuredRootPage
    }

    private var configuredRootPage: some View {
        let page = AnyView(rootPage)
        let framed = AnyView(page.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top))
        let diagnostics = AnyView(framed.sheet(item: $diagnosticReport) { report in
            DiagnosticReportView(report: report)
        })
        let appeared = AnyView(diagnostics.onAppear { handleHomeAppear() })
        let trialChanged = AnyView(appeared.onChange(of: trial.lifetimeSessionsCompleted) { _, _ in handleTrialLifetimeChange() })
        let unlockChanged = AnyView(trialChanged.onChange(of: trial.hasUnlocked) { _, _ in handleTrialUnlockChange() })
        let presetsChanged = AnyView(unlockChanged.onChange(of: store.presets) { _, _ in handlePresetChange() })
        let sessionsChanged = AnyView(presetsChanged.onChange(of: store.recentSessions.count) { _, _ in handleRecentSessionsChange() })
        let selectedChanged = AnyView(sessionsChanged.onChange(of: store.selectedPresetSeconds) { _, _ in handleSelectedPresetChange() })
        let minChanged = AnyView(selectedChanged.onChange(of: store.minHeartRateAlertBPM) { _, _ in handleHeartRateAlertChange() })
        let maxChanged = AnyView(minChanged.onChange(of: store.maxHeartRateAlertBPM) { _, _ in handleHeartRateAlertChange() })
        let temperatureChanged = AnyView(maxChanged.onChange(of: store.temperatureUnit) { _, _ in handleTemperatureUnitChange() })
        let pairedChanged = AnyView(temperatureChanged.onChange(of: watchSync.isPaired) { _, _ in scheduleWatchInstallReminderIfNeeded() })
        let installedChanged = AnyView(pairedChanged.onChange(of: watchSync.isWatchAppInstalled) { _, _ in scheduleWatchInstallReminderIfNeeded() })
        let garminChanged = AnyView(installedChanged.onChange(of: garmin.hasSelectedDevice) { _, _ in
            GarminCompanionManager.shared.sendEntitlement(
                sessionsCompleted: trial.sessionsCompleted,
                hasUnlocked: trial.hasUnlocked
            )
            syncGarminConfiguration()
        })
        let garminInstalledChanged = AnyView(garminChanged.onChange(of: garmin.isAppInstalled) { _, _ in
            GarminCompanionManager.shared.sendEntitlement(
                sessionsCompleted: trial.sessionsCompleted,
                hasUnlocked: trial.hasUnlocked
            )
            syncGarminConfiguration()
        })
        let routed = AnyView(garminInstalledChanged.modifier(RouteNotificationModifier { route in handleNotificationRoute(route) }))
        let timerEditing = AnyView(routed.modifier(TimerEditAlertModifier(isPresented: editingAlertPresented, input: $editingMinutesInput, onSave: { saveEditedPreset() })))
        let deleteConfirmation = AnyView(timerEditing.alert(isPresented: $showingDeleteConfirmation) {
            Alert(
                title: Text(verbatim: L10n.string("history.delete.alert_title")),
                message: Text(verbatim: deleteConfirmationMessage),
                primaryButton: .destructive(Text(verbatim: L10n.string("actions.delete")), action: confirmDeletePendingSession),
                secondaryButton: .cancel(Text(verbatim: L10n.string("actions.cancel")), action: { pendingDeletionSession = nil })
            )
        })
        return AnyView(deleteConfirmation.alert(isPresented: deleteFailureAlertPresented) {
            Alert(
                title: Text(verbatim: L10n.string("history.delete.failed_title")),
                message: Text(verbatim: deleteFailureAlertText),
                dismissButton: .default(Text(verbatim: L10n.string("actions.ok")), action: { deleteFailureMessage = nil })
            )
        })
    }

    private func deleteSession(_ session: HeatSession) async {
        await MainActor.run {
            withAnimation(.easeInOut(duration: 0.2)) {
                store.deleteSession(session)
            }
            pendingDeletionSession = nil
        }

        do {
            try await health.requestAuthorization()
            try await health.deleteSessionFromHealth(session)
        } catch {
            let nsError = error as NSError
            let message = L10n.format(
                "history.delete.health_failed",
                nsError.domain,
                nsError.code,
                nsError.localizedDescription
            )
            await MainActor.run {
                deleteFailureMessage = message
            }
        }
    }

    private func handleTrialLifetimeChange() {
        maybePromptForReview()
        if !trial.canStartSession && !trial.hasUnlocked {
            AnalyticsManager.shared.capture("trial_limit_reached")
        }
        syncTrialStateToWatch()
    }

    private func handleHomeAppear() {
        if !hasCountedLaunch {
            launchCount += 1
            hasCountedLaunch = true
        }
        watchSync.refreshStatus()
        scheduleWatchInstallReminderIfNeeded()
        maybePromptForReview()
        syncTrialStateToWatch()
        syncPresetStateToWatch()
        syncHeartRateAlertStateToWatch()
        syncTemperatureUnitToWatch()
    }

    private func handleTrialUnlockChange() {
        if trial.hasUnlocked {
            AnalyticsManager.shared.capture("unlock_completed")
        }
        syncTrialStateToWatch()
    }

    private func handlePresetChange() {
        syncPresetStateToWatch()
    }

    private func handleRecentSessionsChange() {
        maybePromptForReview()
    }

    private func handleSelectedPresetChange() {
        syncPresetStateToWatch()
    }

    private func handleHeartRateAlertChange() {
        syncHeartRateAlertStateToWatch()
    }

    private func handleTemperatureUnitChange() {
        syncTemperatureUnitToWatch()
    }

    private func confirmDeletePendingSession() {
        guard let session = pendingDeletionSession else { return }
        Task { await deleteSession(session) }
    }

    private var mainPage: some View {
        ScrollView {
            VStack(spacing: 12) {
                HStack {
                    Spacer()

                    Button {
                        softTap()
                        withAnimation(.easeInOut(duration: 0.2)) {
                            showingInsights = true
                        }
                    } label: {
                        Label(L10n.string("insights.open_button"), systemImage: "chart.xyaxis.line")
                            .labelStyle(.iconOnly)
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(8)
                            .background(AppTheme.card.opacity(0.9), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text("insights.open_button"))

                    Button {
                        softTap()
                        withAnimation(.easeInOut(duration: 0.2)) {
                            showingSupport = true
                        }
                    } label: {
                        Label(L10n.string("support.settings_button"), systemImage: "gearshape")
                            .labelStyle(.iconOnly)
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(8)
                            .background(AppTheme.card.opacity(0.9), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }

                if shouldShowWatchStatus {
                    watchStatusPanel
                }

                hero
                presetsPanel
                heartRateAlertsPanel

                if !trial.hasUnlocked {
                    trialPanel
                }

                sessionsPanel
            }
            .frame(maxWidth: .infinity, alignment: .top)
            .padding(.horizontal, 8)
            .safeAreaPadding(.top, 56)
            .safeAreaPadding(.bottom, 12)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .scrollIndicators(.hidden)
    }

    private var insightsPage: some View {
        ScrollView {
            VStack(spacing: 12) {
                HStack {
                    Button {
                        softTap()
                        withAnimation(.easeInOut(duration: 0.2)) {
                            showingInsights = false
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "chevron.left")
                            Text("support.back")
                        }
                        .font(AppTheme.accentFont(14))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .background(AppTheme.card.opacity(0.9), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .buttonStyle(.plain)

                    Spacer()
                }

                insightsHeaderPanel
                insightScalePicker
                insightsSummaryPanel
                heatTimeChartPanel
                durationTrendChartPanel
                heatMixPanel
            }
            .frame(maxWidth: .infinity, alignment: .top)
            .padding(.horizontal, 8)
            .safeAreaPadding(.top, 56)
            .safeAreaPadding(.bottom, 12)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .scrollIndicators(.hidden)
    }

    private var supportPage: some View {
        ScrollView {
            VStack(spacing: 12) {
                HStack {
                    Button {
                        softTap()
                        withAnimation(.easeInOut(duration: 0.2)) {
                            showingSupport = false
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "chevron.left")
                            Text("support.back")
                        }
                        .font(AppTheme.accentFont(14))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .background(AppTheme.card.opacity(0.9), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .buttonStyle(.plain)

                    Spacer()
                }

                supportPanel
            }
            .frame(maxWidth: .infinity, alignment: .top)
            .padding(.horizontal, 8)
            .safeAreaPadding(.top, 56)
            .safeAreaPadding(.bottom, 12)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .scrollIndicators(.hidden)
    }

    private var watchStatusPanel: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Circle()
                    .fill(watchReady ? Color.green : AppTheme.ember)
                    .frame(width: 9, height: 9)

                Text(watchReady ? L10n.string("watch.status.ready") : L10n.string("watch.status.not_ready"))
                    .font(AppTheme.accentFont(14))
                    .lineLimit(2)

                Spacer()
            }

            Text(watchStatusDetail)
                .font(AppTheme.bodyFont(12))
                .foregroundStyle(.white.opacity(0.84))
        }
        .panelStyle()
    }

    private var temperatureUnitToggle: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("settings.temperature_unit.title")
                    .font(AppTheme.accentFont(14))

                Text("settings.temperature_unit.subtitle")
                    .font(AppTheme.bodyFont(12))
                    .foregroundStyle(.white.opacity(0.76))
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 8)

            Button {
                store.setTemperatureUnit(store.temperatureUnit == .celsius ? .fahrenheit : .celsius)
                softTap()
            } label: {
                HStack(spacing: 0) {
                    temperatureUnitOption("C", selected: store.temperatureUnit == .celsius)
                    temperatureUnitOption("F", selected: store.temperatureUnit == .fahrenheit)
                }
                .padding(3)
                .background(.white.opacity(0.12), in: Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L10n.string("settings.temperature_unit.title"))
            .accessibilityValue(store.temperatureUnit.symbol)
            .accessibilityHint(L10n.string("settings.temperature_unit.subtitle"))
        }
        .padding(10)
        .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func temperatureUnitOption(_ label: String, selected: Bool) -> some View {
        Text(label)
            .font(AppTheme.accentFont(13))
            .foregroundStyle(selected ? AppTheme.charcoal : .white.opacity(0.82))
            .frame(width: 30, height: 28)
            .background(selected ? AppTheme.steam : .clear, in: Capsule())
    }

    private var watchStatusDetail: String {
        // A selected Garmin companion takes priority over the Apple Watch
        // status. This prevents Garmin users from seeing an Apple Watch
        // installation warning when their Garmin is the active companion.
        if garmin.hasSelectedDevice {
            if !garmin.isAppInstalled {
                return L10n.string("garmin.install_app")
            }
            if !garmin.isAvailable {
                return L10n.string("garmin.connect_watch")
            }
            return L10n.string("watch.status.ready_detail")
        }

        guard WCSession.isSupported() else {
            return L10n.string("watch.status.unsupported")
        }

        if !watchSync.isPaired {
            return L10n.string("watch.status.not_paired")
        }

        if !watchSync.isWatchAppInstalled {
            return L10n.string("watch.status.not_installed")
        }

        if !watchSync.isReachable {
            return L10n.string("watch.status.offline_sync")
        }

        return L10n.string("watch.status.ready_detail")
    }

    private var shouldShowWatchStatus: Bool {
        if garmin.hasSelectedDevice {
            return !garmin.isAppInstalled
        }
        return watchSync.isPaired && !watchSync.isWatchAppInstalled
    }

    private var trialWatchRequiredMessage: String {
        garmin.hasSelectedDevice
            ? L10n.string("garmin.install_app")
            : L10n.string("trial.watch_required")
    }

    private var hero: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("app.name")
                .font(AppTheme.titleFont(36))
                .foregroundStyle(AppTheme.sand)
                .minimumScaleFactor(0.75)
                .lineLimit(1)

            Text("home.hero.subtitle")
                .font(AppTheme.bodyFont(14))
                .foregroundStyle(.white.opacity(0.94))
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(AppTheme.card.opacity(0.92), in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .stroke(AppTheme.hairline, lineWidth: 1)
        )
    }

    private var presetsPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("timer.section_title")
                    .font(AppTheme.accentFont(16))

                Spacer()

                Text(deviceReady ? L10n.string("timer.edit_hint") : L10n.string("timer.edit_disabled_hint"))
                    .font(AppTheme.bodyFont(12))
                    .foregroundStyle(.white.opacity(0.82))
                    .multilineTextAlignment(.trailing)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 8) {
                ForEach(Array(store.presets.enumerated()), id: \.offset) { index, preset in
                    Button {
                        beginEditingPreset(index: index)
                        softTap()
                    } label: {
                        Text(store.format(seconds: preset))
                            .frame(maxWidth: .infinity)
                            .minimumScaleFactor(0.85)
                            .lineLimit(1)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(AppTheme.steam)
                    .font(AppTheme.accentFont(14))
                    .disabled(!deviceReady)
                }
            }
        }
        .panelStyle()
    }

    private var heartRateAlertsPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("heart_rate.section_title")
                .font(AppTheme.accentFont(16))

            Toggle(L10n.string("heart_rate.minimum_alert"), isOn: minAlertEnabledBinding)
                .tint(AppTheme.steam)
                .font(AppTheme.bodyFont(14))
                .fixedSize(horizontal: false, vertical: true)

            if store.minHeartRateAlertBPM != nil {
                Stepper(value: minAlertValueBinding, in: 40...220, step: 1) {
                    Text(L10n.format("heart_rate.min_value", store.minHeartRateAlertBPM ?? 90))
                        .font(AppTheme.bodyFont(13))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Toggle(L10n.string("heart_rate.maximum_alert"), isOn: maxAlertEnabledBinding)
                .tint(AppTheme.steam)
                .font(AppTheme.bodyFont(14))
                .fixedSize(horizontal: false, vertical: true)

            if store.maxHeartRateAlertBPM != nil {
                Stepper(value: maxAlertValueBinding, in: 40...220, step: 1) {
                    Text(L10n.format("heart_rate.max_value", store.maxHeartRateAlertBPM ?? 170))
                        .font(AppTheme.bodyFont(13))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Text("heart_rate.help")
                .font(AppTheme.bodyFont(12))
                .foregroundStyle(.white.opacity(0.78))
                .fixedSize(horizontal: false, vertical: true)
        }
        .panelStyle()
    }

    private var minAlertEnabledBinding: Binding<Bool> {
        Binding(
            get: { store.minHeartRateAlertBPM != nil },
            set: { enabled in
                softTap()
                store.setHeartRateAlerts(min: enabled ? (store.minHeartRateAlertBPM ?? 90) : nil, max: store.maxHeartRateAlertBPM)
            }
        )
    }

    private var maxAlertEnabledBinding: Binding<Bool> {
        Binding(
            get: { store.maxHeartRateAlertBPM != nil },
            set: { enabled in
                softTap()
                store.setHeartRateAlerts(min: store.minHeartRateAlertBPM, max: enabled ? (store.maxHeartRateAlertBPM ?? 170) : nil)
            }
        )
    }

    private var minAlertValueBinding: Binding<Int> {
        Binding(
            get: { store.minHeartRateAlertBPM ?? 90 },
            set: { value in
                store.setHeartRateAlerts(min: value, max: store.maxHeartRateAlertBPM)
            }
        )
    }

    private var maxAlertValueBinding: Binding<Int> {
        Binding(
            get: { store.maxHeartRateAlertBPM ?? 170 },
            set: { value in
                store.setHeartRateAlerts(min: store.minHeartRateAlertBPM, max: value)
            }
        )
    }

    private var trialPanel: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("trial.section_title")
                .font(AppTheme.accentFont(16))

            Text(L10n.format("trial.remaining", trial.remainingFreeSessions))
                .font(AppTheme.bodyFont(14))

            Text(trial.canStartSession ? L10n.string("trial.unlock_anytime") : L10n.string("trial.unlock_to_continue"))
                .font(AppTheme.bodyFont(12))
                .foregroundStyle(.white.opacity(0.82))
                .fixedSize(horizontal: false, vertical: true)

            if !deviceReady {
                Text(trialWatchRequiredMessage)
                    .font(AppTheme.bodyFont(12))
                    .foregroundStyle(.white.opacity(0.82))
                    .fixedSize(horizontal: false, vertical: true)
            }

            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    unlockButton
                    restoreButton
                }

                VStack(alignment: .leading, spacing: 8) {
                    unlockButton
                    restoreButton
                }
            }

            if purchase.isLoadingProducts {
                HStack(spacing: 8) {
                    ProgressView()
                        .tint(.white)
                    Text("purchase.loading")
                        .font(AppTheme.bodyFont(12))
                        .foregroundStyle(.white.opacity(0.82))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            if let message = purchase.lastErrorMessage {
                Text(message)
                    .font(AppTheme.bodyFont(12))
                    .foregroundStyle(.white.opacity(0.82))
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 8) {
                    Button("actions.retry") {
                        softTap()
                        Task { await purchase.loadProducts() }
                    }
                    .buttonStyle(.bordered)
                    .tint(AppTheme.steam)
                    .font(AppTheme.accentFont(12))

                    Button("actions.clear") {
                        softTap()
                        purchase.clearLastError()
                    }
                    .buttonStyle(.bordered)
                    .tint(AppTheme.sand)
                    .font(AppTheme.accentFont(12))
                }
            }
        }
        .panelStyle()
    }

    private var unlockButton: some View {
        Button("trial.unlock_now") {
            softTap()
            AnalyticsManager.shared.capture("unlock_started")
            purchase.clearLastError()
            Task {
                if let product = purchase.products.first {
                    await purchase.purchase(product)
                } else {
                    await purchase.purchaseFirstAvailableProduct()
                }
            }
        }
        .buttonStyle(.borderedProminent)
        .tint(AppTheme.ember)
        .font(AppTheme.accentFont(14))
        .disabled(purchase.isLoadingProducts)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var restoreButton: some View {
        Button("trial.restore_purchase") {
            softTap()
            AnalyticsManager.shared.capture("restore_purchase_started")
            Task {
                await purchase.restore()
                syncTrialStateToWatch()
            }
        }
        .buttonStyle(.bordered)
        .tint(AppTheme.sand)
        .font(AppTheme.accentFont(14))
        .disabled(purchase.isLoadingProducts)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var supportPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("support.section_title")
                .font(AppTheme.accentFont(16))

            temperatureUnitToggle
            monthlyInsightsNotificationToggle

            LinkRow(titleKey: "support.privacy_policy", subtitleKey: "support.view", destination: privacyPolicyURL)
            LinkRow(titleKey: "support.contact_feedback", subtitle: "app.inventory.me@gmail.com", destination: contactURL)
            LinkRow(titleKey: "support.request_feature", subtitleKey: "support.send_idea", destination: featureRequestURL)

            Button {
                softTap()
                Task {
                    await purchase.refreshEntitlements()
                    syncTrialStateToWatch()
                    WatchSyncManager.shared.sendPresets(store.presets, selectedPresetSeconds: store.selectedPresetSeconds)
                    WatchSyncManager.shared.sendTemperatureUnit(store.temperatureUnit)
                    garmin.sendEntitlement(sessionsCompleted: trial.sessionsCompleted, hasUnlocked: trial.hasUnlocked)
                    syncGarminConfiguration()
                    garmin.refresh()
                }
            } label: {
                HStack {
                    Text("support.sync_unlock_watch")
                        .font(AppTheme.accentFont(14))
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Image(systemName: "arrow.triangle.2.circlepath")
                        .foregroundStyle(AppTheme.steam)
                }
                .padding(10)
                .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(purchase.isLoadingProducts)

            Button {
                softTap()
                AnalyticsManager.shared.capture("garmin_connect_started")
                garmin.requestDeviceSelection()
            } label: {
                HStack {
                    Text(garmin.hasSelectedDevice
                         ? L10n.string("garmin.choose_watch")
                         : L10n.string("garmin.connect_watch"))
                        .font(AppTheme.accentFont(14))
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Image(systemName: "dot.radiowaves.left.and.right")
                        .foregroundStyle(AppTheme.steam)
                }
                .padding(10)
                .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(.plain)

            if let connectionMessage = garmin.connectionMessage {
                Text(connectionMessage)
                    .font(AppTheme.bodyFont(12))
                    .foregroundStyle(.white.opacity(0.88))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.updatesFrequently)
            }

            Button {
                do {
                    diagnosticReport = DiagnosticReport(url: try DiagnosticsManager.shared.makeReport())
                    diagnosticError = nil
                } catch {
                    diagnosticError = L10n.string("diagnostics.export_failed")
                }
            } label: {
                Label(L10n.string("diagnostics.share"), systemImage: "doc.text.magnifyingglass")
                    .font(AppTheme.accentFont(14))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
                    .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
            }
            .buttonStyle(.plain)
            if let diagnosticError {
                Text(diagnosticError).font(AppTheme.bodyFont(12)).foregroundStyle(.white)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("support.watch_tip.title")
                    .font(AppTheme.accentFont(13))
                    .foregroundStyle(.white)
                Text(garmin.hasSelectedDevice ? "support.watch_tip.garmin" : "support.watch_tip.apple")
                    .font(AppTheme.bodyFont(12))
                    .foregroundStyle(.white.opacity(0.82))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
            .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))

            Button {
                softTap()
                requestReview()
                openURL(appReviewURL)
            } label: {
                HStack {
                    Text("support.leave_review")
                        .font(AppTheme.accentFont(14))
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Image(systemName: "star.bubble")
                        .foregroundStyle(AppTheme.sand)
                }
                .padding(10)
                .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(.plain)

            Button {
                softTap()
                openURL(websiteURL)
            } label: {
                HStack {
                    Text("support.website")
                        .font(AppTheme.accentFont(14))
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Image(systemName: "globe")
                        .foregroundStyle(AppTheme.sand)
                }
                .padding(10)
                .frame(maxWidth: .infinity)
                .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(.plain)

            Text(appVersionText)
                .font(AppTheme.bodyFont(11))
                .foregroundStyle(.white.opacity(0.58))
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.top, 4)
        }
        .panelStyle()
    }

    private var monthlyInsightsNotificationToggle: some View {
        Toggle(isOn: $monthlyInsightsNotificationsEnabled) {
            VStack(alignment: .leading, spacing: 2) {
                Text("settings.monthly_insights_notifications.title")
                    .font(AppTheme.accentFont(14))
                    .foregroundStyle(.white)
                    .fixedSize(horizontal: false, vertical: true)
                Text("settings.monthly_insights_notifications.subtitle")
                    .font(AppTheme.bodyFont(12))
                    .foregroundStyle(.white.opacity(0.76))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .toggleStyle(.switch)
        .tint(AppTheme.steam)
        .padding(10)
        .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .onChange(of: monthlyInsightsNotificationsEnabled) { _, isEnabled in
            softTap()
            SaunaLogLocalNotificationManager.shared.scheduleMonthlyInsightsNotifications(isEnabled: isEnabled)
        }
    }

    private var sessionsPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("history.section_title")
                .font(AppTheme.accentFont(16))

            if store.recentSessions.isEmpty {
                Text("history.empty")
                    .font(AppTheme.bodyFont(14))
                    .foregroundStyle(.white.opacity(0.84))
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                List {
                    ForEach(Array(store.recentSessions.prefix(10))) { session in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(L10n.format("history.row.title", session.activityType.displayName, session.actualDurationSeconds / 60))
                                .font(AppTheme.accentFont(14))
                                .fixedSize(horizontal: false, vertical: true)
                            Text(L10n.format("history.row.heart_rate", Int(session.averageHeartRate), Int(session.maxHeartRate)))
                                .font(AppTheme.bodyFont(12))
                                .foregroundStyle(.white.opacity(0.78))
                                .fixedSize(horizontal: false, vertical: true)
                            Text(L10n.format(
                                "history.row.energy_cold",
                                Int(session.activeCalories.rounded()),
                                Int(session.totalCalories.rounded()),
                                session.hadColdShower ? L10n.string("common.yes") : L10n.string("common.no")
                            ))
                                .font(AppTheme.bodyFont(12))
                                .foregroundStyle(.white.opacity(0.78))
                                .fixedSize(horizontal: false, vertical: true)
                            if let temperature = session.temperatureCelsius, let humidity = session.humidityPercent {
                                Text(L10n.format(
                                    session.environmentWasDefault == true ? "history.row.environment_default" : "history.row.environment",
                                    store.formatTemperature(temperature),
                                    Int(humidity.rounded())
                                ))
                                    .font(AppTheme.bodyFont(12))
                                    .foregroundStyle(.white.opacity(0.78))
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                        .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .padding(.vertical, 4)
                        .listRowInsets(EdgeInsets())
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                            Button(role: .destructive) {
                                softTap()
                                pendingDeletionSession = session
                                let activityName = session.activityType.displayName.lowercased()
                                deleteConfirmationMessage = L10n.format("history.delete.message", activityName)
                                showingDeleteConfirmation = true
                            } label: {
                                Label(L10n.string("actions.delete"), systemImage: "trash")
                            }
                        }
                    }
                }
                .listStyle(.plain)
                .scrollDisabled(false)
                .frame(height: min(CGFloat(store.recentSessions.count) * 96 + 8, 520))
                .background(Color.clear)
            }

            if !store.deletedSessions.isEmpty {
                Divider().overlay(.white.opacity(0.14))

                Text("history.deleted_trace.title")
                    .font(AppTheme.accentFont(14))
                    .foregroundStyle(.white.opacity(0.86))

                ForEach(Array(store.deletedSessions.prefix(10))) { session in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(L10n.format("history.row.title", session.activityType.displayName, session.actualDurationSeconds / 60))
                            .font(AppTheme.accentFont(13))
                            .fixedSize(horizontal: false, vertical: true)
                        Text(L10n.format("history.row.heart_rate", Int(session.averageHeartRate), Int(session.maxHeartRate)))
                            .font(AppTheme.bodyFont(11))
                            .foregroundStyle(.white.opacity(0.72))
                            .fixedSize(horizontal: false, vertical: true)
                        Text(L10n.format("history.row.energy", Int(session.activeCalories.rounded()), Int(session.totalCalories.rounded())))
                            .font(AppTheme.bodyFont(11))
                            .foregroundStyle(.white.opacity(0.72))
                            .fixedSize(horizontal: false, vertical: true)
                        Text("history.deleted_trace.note")
                            .font(AppTheme.bodyFont(10))
                            .foregroundStyle(.orange.opacity(0.9))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
                    .background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
            }
        }
        .panelStyle()
    }


    private var insightsHeaderPanel: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("insights.section_title")
                .font(AppTheme.titleFont(30))
                .foregroundStyle(AppTheme.sand)
                .minimumScaleFactor(0.75)
                .lineLimit(1)

            Text("insights.subtitle")
                .font(AppTheme.bodyFont(13))
                .foregroundStyle(.white.opacity(0.86))
                .fixedSize(horizontal: false, vertical: true)
        }
        .panelStyle()
    }

    private var insightScalePicker: some View {
        HStack(spacing: 8) {
            ForEach(InsightScale.displayOrder) { scale in
                let isSelected = selectedInsightScale == scale

                Button {
                    softTap()
                    withAnimation(.easeInOut(duration: 0.18)) {
                        selectedInsightScale = scale
                        selectedInsightOffset = 0
                    }
                } label: {
                    Text(L10n.string(scale.titleKey))
                        .font(AppTheme.accentFont(13))
                        .foregroundStyle(isSelected ? AppTheme.charcoal : .white.opacity(0.94))
                        .lineLimit(1)
                        .minimumScaleFactor(0.82)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                        .background(
                            isSelected ? AppTheme.steam : .white.opacity(0.12),
                            in: Capsule()
                        )
                        .overlay(
                            Capsule()
                                .stroke(isSelected ? AppTheme.steam.opacity(0.95) : .white.opacity(0.28), lineWidth: 1)
                        )
                }
                .buttonStyle(.plain)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("insights.scale.picker"))
    }

    private var insightsSummaryPanel: some View {
        let summary = insightSummary

        return LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
            InsightMetricCard(titleKey: "insights.metric.total_heat", value: formatMinutes(summary.totalHeatMinutes))
            InsightMetricCard(titleKey: "insights.metric.heat_per_day", value: formatMinutes(summary.heatMinutesPerDay))
            InsightMetricCard(titleKey: "insights.metric.sessions", value: "\(summary.sessions)")
            InsightMetricCard(titleKey: "insights.metric.average_hr", value: summary.averageHeartRate > 0 ? L10n.format("insights.value.bpm", summary.averageHeartRate) : L10n.string("insights.value.no_data"))
            InsightMetricCard(titleKey: "insights.metric.heat_load", value: summary.sessions > 0 ? "\(summary.heatLoadScore)" : L10n.string("insights.value.no_data"))
        }
        .panelStyle()
    }

    private var heatTimeChartPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(L10n.format("insights.chart.heat_time", L10n.string(selectedInsightScale.bucketTitleKey).lowercased()))
                        .font(AppTheme.accentFont(16))

                    Text("insights.window.swipe_hint")
                        .font(AppTheme.bodyFont(11))
                        .foregroundStyle(.white.opacity(0.68))
                }

                Spacer(minLength: 8)

                insightWindowControls
            }

            if heatTimeRows.isEmpty {
                insightEmptyText
            } else {
                Chart(heatTimeRows) { row in
                    BarMark(
                        x: .value(L10n.string(selectedInsightScale.bucketAxisKey), row.label),
                        y: .value(L10n.string("insights.axis.minutes"), row.minutes)
                    )
                    .foregroundStyle(AppTheme.steam.gradient)
                    .cornerRadius(5)
                }
                .chartYAxis {
                    AxisMarks(position: .leading) { _ in
                        AxisGridLine().foregroundStyle(.white.opacity(0.12))
                        AxisValueLabel().foregroundStyle(.white.opacity(0.7))
                    }
                }
                .chartXAxis {
                    AxisMarks { _ in
                        AxisValueLabel().foregroundStyle(.white.opacity(0.7))
                    }
                }
                .frame(height: 190)
            }
        }
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 24)
                .onEnded { value in
                    guard abs(value.translation.width) > abs(value.translation.height) else { return }
                    if value.translation.width < -30 {
                        moveInsightWindow(.older)
                    } else if value.translation.width > 30 {
                        moveInsightWindow(.newer)
                    }
                }
        )
        .panelStyle()
    }

    private var insightWindowControls: some View {
        HStack(spacing: 5) {
            Button {
                moveInsightWindow(.older)
            } label: {
                Image(systemName: "chevron.left")
                    .font(AppTheme.accentFont(11))
                    .frame(width: 24, height: 28)
                    .background(canMoveInsightWindow(.older) ? .white.opacity(0.12) : .white.opacity(0.04), in: Circle())
            }
            .disabled(!canMoveInsightWindow(.older))
            .foregroundStyle(canMoveInsightWindow(.older) ? .white : .white.opacity(0.35))
            .buttonStyle(.plain)

            Text(insightWindowLabel)
                .font(AppTheme.accentFont(12))
                .foregroundStyle(AppTheme.charcoal)
                .lineLimit(1)
                .minimumScaleFactor(0.72)
                .padding(.horizontal, 9)
                .padding(.vertical, 7)
                .background(AppTheme.steam, in: Capsule())

            Button {
                moveInsightWindow(.newer)
            } label: {
                Image(systemName: "chevron.right")
                    .font(AppTheme.accentFont(11))
                    .frame(width: 24, height: 28)
                    .background(canMoveInsightWindow(.newer) ? .white.opacity(0.12) : .white.opacity(0.04), in: Circle())
            }
            .disabled(!canMoveInsightWindow(.newer))
            .foregroundStyle(canMoveInsightWindow(.newer) ? .white : .white.opacity(0.35))
            .buttonStyle(.plain)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(insightWindowLabel))
    }

    private var durationTrendChartPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("insights.chart.duration_trend")
                .font(AppTheme.accentFont(16))

            if durationTrendRows.count < 2 {
                insightEmptyText
            } else {
                Chart(durationTrendRows) { row in
                    LineMark(
                        x: .value(L10n.string(selectedInsightScale.bucketAxisKey), row.label),
                        y: .value(L10n.string("insights.axis.minutes"), row.averageMinutes)
                    )
                    .foregroundStyle(AppTheme.ember)
                    .interpolationMethod(.catmullRom)

                    PointMark(
                        x: .value(L10n.string(selectedInsightScale.bucketAxisKey), row.label),
                        y: .value(L10n.string("insights.axis.minutes"), row.averageMinutes)
                    )
                    .foregroundStyle(AppTheme.sand)
                }
                .chartYAxis {
                    AxisMarks(position: .leading) { _ in
                        AxisGridLine().foregroundStyle(.white.opacity(0.12))
                        AxisValueLabel().foregroundStyle(.white.opacity(0.7))
                    }
                }
                .chartXAxis {
                    AxisMarks { _ in
                        AxisValueLabel().foregroundStyle(.white.opacity(0.7))
                    }
                }
                .frame(height: 190)
            }
        }
        .panelStyle()
    }

    private var heatMixPanel: some View {
        let mix = heatMix
        let total = max(1, mix.sauna + mix.steam)
        let saunaRatio = CGFloat(mix.sauna) / CGFloat(total)
        let steamRatio = CGFloat(mix.steam) / CGFloat(total)

        return VStack(alignment: .leading, spacing: 10) {
            Text("insights.chart.heat_mix")
                .font(AppTheme.accentFont(16))

            if mix.sauna + mix.steam == 0 {
                insightEmptyText
            } else {
                GeometryReader { proxy in
                    HStack(spacing: 0) {
                        Rectangle()
                            .fill(AppTheme.ember.gradient)
                            .frame(width: proxy.size.width * saunaRatio)
                        Rectangle()
                            .fill(AppTheme.steam.gradient)
                            .frame(width: proxy.size.width * steamRatio)
                    }
                }
                .frame(height: 18)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

                HStack {
                    mixLegend(color: AppTheme.ember, title: L10n.string("activity.sauna"), count: mix.sauna)
                    Spacer(minLength: 8)
                    mixLegend(color: AppTheme.steam, title: L10n.string("activity.steam_room"), count: mix.steam)
                }
            }
        }
        .panelStyle()
    }

    private var insightEmptyText: some View {
        Text("insights.empty")
            .font(AppTheme.bodyFont(13))
            .foregroundStyle(.white.opacity(0.78))
            .fixedSize(horizontal: false, vertical: true)
    }

    private func mixLegend(color: Color, title: String, count: Int) -> some View {
        HStack(spacing: 6) {
            Circle()
                .fill(color)
                .frame(width: 8, height: 8)
            Text("\(title) · \(count)")
                .font(AppTheme.bodyFont(12))
                .foregroundStyle(.white.opacity(0.8))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
    }

    private var insightDateRange: DateInterval {
        selectedInsightScale.range(offset: selectedInsightOffset)
    }

    private var insightWindowLabel: String {
        selectedInsightScale.windowLabel(for: selectedInsightOffset)
    }

    private var insightSessions: [HeatSession] {
        let range = insightDateRange
        return store.recentSessions
            .filter { $0.startDate >= range.start && $0.startDate < range.end }
            .sorted { $0.startDate < $1.startDate }
    }

    private var insightSummary: InsightSummary {
        let sessions = insightSessions
        let totalDurationMinutes = sessions.reduce(0) { $0 + max(0, $1.actualDurationSeconds / 60) }
        let hrSessions = sessions.filter { $0.averageHeartRate > 0 }
        let averageHR = hrSessions.isEmpty ? 0 : Int((hrSessions.reduce(0.0) { $0 + $1.averageHeartRate } / Double(hrSessions.count)).rounded())
        let activeDayCount = max(1, Set(sessions.map { Calendar.current.startOfDay(for: $0.startDate) }).count)

        return InsightSummary(
            totalHeatMinutes: totalDurationMinutes,
            heatMinutesPerDay: Int((Double(totalDurationMinutes) / Double(activeDayCount)).rounded()),
            sessions: sessions.count,
            averageHeartRate: averageHR,
            heatLoadScore: heatLoadScore(totalMinutes: totalDurationMinutes, averageHeartRate: averageHR, sessions: sessions.count)
        )
    }

    private var heatTimeRows: [InsightBucketRow] {
        selectedInsightScale.buckets(in: insightDateRange).map { bucket in
            let minutes = store.recentSessions
                .filter { $0.startDate >= bucket.start && $0.startDate < bucket.end }
                .reduce(0) { $0 + max(0, $1.actualDurationSeconds / 60) }
            return InsightBucketRow(id: bucket.start, label: bucket.label, minutes: minutes)
        }
    }

    private var durationTrendRows: [DurationTrendRow] {
        selectedInsightScale.buckets(in: insightDateRange).compactMap { bucket in
            let sessions = store.recentSessions.filter { $0.startDate >= bucket.start && $0.startDate < bucket.end }
            guard !sessions.isEmpty else { return nil }
            let totalMinutes = sessions.reduce(0) { $0 + max(0, $1.actualDurationSeconds / 60) }
            return DurationTrendRow(id: bucket.start, label: bucket.label, averageMinutes: max(1, totalMinutes / sessions.count))
        }
    }

    private var heatMix: HeatMix {
        HeatMix(
            sauna: insightSessions.filter { $0.activityType == .sauna }.count,
            steam: insightSessions.filter { $0.activityType == .steamRoom }.count
        )
    }

    private func heatLoadScore(totalMinutes: Int, averageHeartRate: Int, sessions: Int) -> Int {
        guard sessions > 0 else { return 0 }

        let durationComponent = min(45.0, Double(totalMinutes) / 180.0 * 45.0)
        let heartRateComponent = averageHeartRate > 0 ? min(45.0, Double(averageHeartRate) / 180.0 * 45.0) : 0
        let consistencyComponent = min(10.0, Double(sessions) * 2.5)

        return Int((durationComponent + heartRateComponent + consistencyComponent).rounded())
    }

    private func canMoveInsightWindow(_ direction: InsightWindowDirection) -> Bool {
        switch direction {
        case .older:
            return selectedInsightOffset > selectedInsightScale.minimumOffset
        case .newer:
            return selectedInsightOffset < 0
        }
    }

    private func moveInsightWindow(_ direction: InsightWindowDirection) {
        guard canMoveInsightWindow(direction) else { return }

        softTap()
        withAnimation(.easeInOut(duration: 0.18)) {
            switch direction {
            case .older:
                selectedInsightOffset -= 1
            case .newer:
                selectedInsightOffset += 1
            }
        }
    }

    private func formatMinutes(_ minutes: Int) -> String {
        if minutes >= 60 {
            return L10n.format("insights.value.hours_minutes", minutes / 60, minutes % 60)
        }
        return L10n.format("insights.value.minutes", minutes)
    }

    private func handleNotificationRoute(_ route: SaunaLogLocalNotificationManager.Route) {
        switch route {
        case .insights:
            selectedInsightScale = .month
            withAnimation(.easeInOut(duration: 0.2)) {
                showingSupport = false
                showingInsights = true
            }
        }
    }

    private func beginEditingPreset(index: Int) {
        guard deviceReady else { return }
        guard store.presets.indices.contains(index) else { return }
        editingPresetIndex = index
        editingMinutesInput = String(max(1, store.presets[index] / 60))
    }

    private func saveEditedPreset() {
        guard let index = editingPresetIndex else { return }
        guard let minutes = Int(editingMinutesInput), minutes > 0 else { return }

        if store.updatePreset(at: index, minutes: minutes) {
            syncPresetStateToWatch()
            softTap()
        }

        editingPresetIndex = nil
    }

    private func maybePromptForReview() {
        guard trial.shouldPromptForReview else { return }
        requestReview()
        trial.markReviewPromptShown()
        successTap()
    }

    private func syncTrialStateToWatch() {
        WatchSyncManager.shared.sendTrialProgress(
            sessionsCompleted: trial.sessionsCompleted,
            lifetimeSessionsCompleted: trial.lifetimeSessionsCompleted,
            hasUnlocked: trial.hasUnlocked
        )
    }

    private func syncPresetStateToWatch() {
        WatchSyncManager.shared.sendPresets(store.presets, selectedPresetSeconds: store.selectedPresetSeconds)
        syncGarminConfiguration()
    }

    private func syncHeartRateAlertStateToWatch() {
        WatchSyncManager.shared.sendHeartRateAlerts(min: store.minHeartRateAlertBPM, max: store.maxHeartRateAlertBPM)
    }

    private func syncTemperatureUnitToWatch() {
        WatchSyncManager.shared.sendTemperatureUnit(store.temperatureUnit)
        syncGarminConfiguration()
    }

    private func syncGarminConfiguration() {
        let sauna = store.environmentalDefaults(for: .sauna)
        let steam = store.environmentalDefaults(for: .steamRoom)
        GarminCompanionManager.shared.sendConfiguration(
            presets: store.presets,
            selectedPresetSeconds: store.selectedPresetSeconds,
            temperatureUnit: store.temperatureUnit,
            saunaTemperatureCelsius: sauna.temperatureCelsius,
            saunaHumidityPercent: sauna.humidityPercent,
            steamTemperatureCelsius: steam.temperatureCelsius,
            steamHumidityPercent: steam.humidityPercent
        )
    }

    private func scheduleWatchInstallReminderIfNeeded() {
        SaunaLogLocalNotificationManager.shared.scheduleWatchInstallReminderIfNeeded(
            isPaired: watchSync.isPaired,
            isWatchAppInstalled: watchSync.isWatchAppInstalled
        )
    }

    private func softTap() {
        let generator = UIImpactFeedbackGenerator(style: .light)
        generator.impactOccurred()
    }

    private func successTap() {
        let generator = UINotificationFeedbackGenerator()
        generator.notificationOccurred(.success)
    }

    private var appVersionText: String {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "-"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "-"
        return L10n.format("support.version_format", version, build)
    }

    private func mailURL(subjectKey: String) -> URL {
        let subject = L10n.string(subjectKey)
            .addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
        return URL(string: "mailto:app.inventory.me@gmail.com?subject=\(subject)")!
    }
}


private struct InsightMetricCard: View {
    let titleKey: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(L10n.string(titleKey))
                .font(AppTheme.bodyFont(11))
                .foregroundStyle(.white.opacity(0.72))
                .lineLimit(2)
                .minimumScaleFactor(0.75)
            Text(value)
                .font(AppTheme.accentFont(22))
                .foregroundStyle(AppTheme.sand)
                .lineLimit(1)
                .minimumScaleFactor(0.65)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

private enum InsightScale: String, CaseIterable, Identifiable {
    case week
    case month
    case year

    static let displayOrder: [InsightScale] = [.week, .month, .year]

    var id: String { rawValue }

    var titleKey: String {
        switch self {
        case .week: return "insights.scale.week"
        case .month: return "insights.scale.month"
        case .year: return "insights.scale.year"
        }
    }

    var bucketTitleKey: String {
        switch self {
        case .week: return "insights.bucket.day"
        case .month: return "insights.bucket.week"
        case .year: return "insights.bucket.month"
        }
    }

    var bucketAxisKey: String {
        switch self {
        case .week: return "insights.axis.day"
        case .month: return "insights.axis.week"
        case .year: return "insights.axis.month"
        }
    }

    var minimumOffset: Int {
        switch self {
        case .week: return -3
        case .month: return -2
        case .year: return -1
        }
    }

    func range(containing date: Date) -> DateInterval {
        let calendar = Calendar.current
        switch self {
        case .week:
            return calendar.dateInterval(of: .weekOfYear, for: date) ?? DateInterval(start: date, duration: 7 * 24 * 60 * 60)
        case .month:
            return calendar.dateInterval(of: .month, for: date) ?? DateInterval(start: date, duration: 30 * 24 * 60 * 60)
        case .year:
            return calendar.dateInterval(of: .year, for: date) ?? DateInterval(start: date, duration: 365 * 24 * 60 * 60)
        }
    }

    func range(offset: Int) -> DateInterval {
        let calendar = Calendar.current
        let component: Calendar.Component

        switch self {
        case .week:
            component = .weekOfYear
        case .month:
            component = .month
        case .year:
            component = .year
        }

        let clampedOffset = min(0, max(minimumOffset, offset))
        let shiftedDate = calendar.date(byAdding: component, value: clampedOffset, to: Date()) ?? Date()
        return range(containing: shiftedDate)
    }

    func windowLabel(for offset: Int) -> String {
        switch self {
        case .week:
            if offset == 0 { return L10n.string("insights.window.this_week") }
            if offset == -1 { return L10n.string("insights.window.last_week") }
            return L10n.format("insights.window.weeks_ago", abs(offset))
        case .month:
            if offset == 0 { return L10n.string("insights.window.this_month") }
            if offset == -1 { return L10n.string("insights.window.last_month") }
            return L10n.format("insights.window.months_ago", abs(offset))
        case .year:
            return offset == 0 ? L10n.string("insights.window.this_year") : L10n.string("insights.window.last_year")
        }
    }

    func buckets(in range: DateInterval) -> [InsightBucket] {
        let calendar = Calendar.current
        let formatter = DateFormatter()

        switch self {
        case .week:
            formatter.setLocalizedDateFormatFromTemplate("EEE")
            return (0..<7).compactMap { offset in
                guard let start = calendar.date(byAdding: .day, value: offset, to: range.start),
                      let end = calendar.date(byAdding: .day, value: 1, to: start) else { return nil }
                return InsightBucket(start: start, end: end, label: formatter.string(from: start))
            }
        case .month:
            formatter.setLocalizedDateFormatFromTemplate("MMM d")
            var buckets: [InsightBucket] = []
            var start = range.start
            while start < range.end {
                guard let end = calendar.date(byAdding: .day, value: 7, to: start) else { break }
                buckets.append(InsightBucket(start: start, end: min(end, range.end), label: formatter.string(from: start)))
                start = end
            }
            return buckets
        case .year:
            formatter.setLocalizedDateFormatFromTemplate("MMM")
            return (0..<12).compactMap { offset in
                guard let start = calendar.date(byAdding: .month, value: offset, to: range.start),
                      let end = calendar.date(byAdding: .month, value: 1, to: start) else { return nil }
                return InsightBucket(start: start, end: end, label: formatter.string(from: start))
            }
        }
    }
}

private enum InsightWindowDirection {
    case older
    case newer
}

private struct InsightSummary {
    let totalHeatMinutes: Int
    let heatMinutesPerDay: Int
    let sessions: Int
    let averageHeartRate: Int
    let heatLoadScore: Int
}

private struct InsightBucket {
    let start: Date
    let end: Date
    let label: String
}

private struct InsightBucketRow: Identifiable {
    let id: Date
    let label: String
    let minutes: Int
}

private struct DurationTrendRow: Identifiable {
    let id: Date
    let label: String
    let averageMinutes: Int
}

private struct HeatMix {
    let sauna: Int
    let steam: Int
}

private struct LinkRow: View {
    let titleKey: String
    var subtitle: String? = nil
    var subtitleKey: String? = nil
    let destination: URL

    var body: some View {
        Link(destination: destination) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.string(titleKey))
                        .font(AppTheme.accentFont(14))
                        .foregroundStyle(.white)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(subtitle ?? L10n.string(subtitleKey ?? ""))
                        .font(AppTheme.bodyFont(12))
                        .foregroundStyle(.white.opacity(0.78))
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer()

                Image(systemName: "arrow.up.right")
                    .foregroundStyle(AppTheme.sand)
            }
            .padding(10)
            .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }
}

private extension View {
    func panelStyle() -> some View {
        self
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(AppTheme.card.opacity(0.9), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .stroke(AppTheme.hairline, lineWidth: 1)
            )
    }
}
