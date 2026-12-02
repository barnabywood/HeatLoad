import Foundation
import Combine
import OSLog

#if os(iOS) && !targetEnvironment(simulator)
@preconcurrency import ConnectIQ
#endif

@MainActor
public final class GarminCompanionManager: NSObject, ObservableObject {
    public static let shared = GarminCompanionManager()

    private enum Keys {
        static let devices = "garmin.companion.devices"
        static let receivedSessionIDs = "garmin.companion.receivedSessionIDs"
    }

    private static let logger = Logger(subsystem: "com.barnabywood.saunalog", category: "Garmin")

    private static let appUUID = UUID(uuidString: "667D6844-184E-40CC-AA46-AC6A98EF68BB")!
    // The Connect IQ Store UUID is normally supplied when the app is published.
    // Until then, the manifest UUID is used for development builds.
    private static let storeUUID = appUUID

    @Published public private(set) var isAvailable = false
    @Published public private(set) var isAppInstalled = false
    @Published public private(set) var deviceName: String?
    @Published public private(set) var hasSelectedDevice = false

    @Published public private(set) var connectionMessage: String?

    public var onSessionReceived: ((HeatSession, Int?) -> Void)?

#if os(iOS) && !targetEnvironment(simulator)
    private lazy var connectIQ = ConnectIQ.sharedInstance()!
    private var registrationGeneration = UUID()
    private var didInitialize = false
    private var readyDevices: Set<String> = []
    private var activationConfirmedDevices: Set<String> = []
    private var latestMessages: [String: [String: Any]] = [:]
    private var pendingMessages: [String: [String: [String: Any]]] = [:]
    private var sendingDevices: Set<String> = []
    private var retryTasks: [String: Task<Void, Never>] = [:]
    private var retryCounts: [String: Int] = [:]
    private var devices: [IQDevice] = []
    private var deviceStatuses: [String: IQDeviceStatus] = [:]
    private var deviceInstallation: [String: Bool] = [:]
#endif

    private override init() {
        super.init()
    }

    public func activate() {
#if os(iOS) && !targetEnvironment(simulator)
        guard !didInitialize else { return }
        didInitialize = true
        DiagnosticLog.shared.record("Garmin SDK initialization started")
        connectIQ.initialize(
            withUrlScheme: "saunalog-ciq",
            uiOverrideDelegate: self,
            stateRestorationIdentifier: "SaunaLogGarmin"
        )
        DiagnosticLog.shared.record("Garmin SDK initialized")
        restoreDevices()
#else
        isAvailable = false
#endif
    }

    public func requestDeviceSelection() {
#if os(iOS) && !targetEnvironment(simulator)
        // Ensure a tap from Settings always has an initialized SDK session.
        activate()
        connectionMessage = L10n.string("garmin.status.choose")
        DiagnosticLog.shared.record("Garmin device picker requested")
        Self.logger.info("Opening Garmin Connect device selection")
        connectIQ.showDeviceSelection()
#endif
    }

    public func refresh() {
#if os(iOS) && !targetEnvironment(simulator)
        for device in devices {
            deviceStatuses[device.uuid.uuidString] = connectIQ.getDeviceStatus(device)
            if readyDevices.contains(device.uuid.uuidString) {
                refreshAppStatus(for: device)
                retryCounts[device.uuid.uuidString] = 0
                flushMessages(for: device)
            }
        }
        publishDeviceState()
#endif
    }

    public func installOrConnect() {
#if os(iOS) && !targetEnvironment(simulator)
        guard let device = preferredDevice else {
            requestDeviceSelection()
            return
        }
        // Sync remains useful for both store and sideloaded watch apps.
        // Do not send testers to an unpublished Store UUID.
        connectionMessage = L10n.string("garmin.status.connecting")
        retryCounts[device.uuid.uuidString] = 0
        pendingMessages[device.uuid.uuidString] = latestMessages
        refresh()

#endif
    }

    public func handleOpenURL(_ url: URL) {
#if os(iOS) && !targetEnvironment(simulator)
        guard url.scheme?.lowercased() == "saunalog-ciq" else { return }
        activate()
        guard let selected = connectIQ.parseDeviceSelectionResponse(from: url) as? [IQDevice] else {
            connectionMessage = L10n.string("garmin.status.selection_failed")
            return
        }
        DiagnosticLog.shared.record("Garmin picker returned \(selected.count) devices")
        Self.logger.info("Garmin selection returned \(selected.count) devices")
        register(selected)
        connectionMessage = L10n.string(selected.isEmpty ? "garmin.status.no_selection" : "garmin.status.connecting")
#else
        _ = url
#endif
    }

    public func sendEntitlement(sessionsCompleted: Int, hasUnlocked: Bool) {
#if os(iOS) && !targetEnvironment(simulator)
        let message: [String: Any] = [
            "type": "saunaLog.entitlement",
            "authorized": true,
            "unlocked": hasUnlocked,
            "sessionsCompleted": sessionsCompleted,
            "freeSessionLimit": 3
        ]
        queue(message)
#else
        _ = sessionsCompleted
        _ = hasUnlocked
#endif
    }

    public func sendConfiguration(
        presets: [Int],
        selectedPresetSeconds: Int,
        temperatureUnit: TemperatureUnit,
        saunaTemperatureCelsius: Double,
        saunaHumidityPercent: Double,
        steamTemperatureCelsius: Double,
        steamHumidityPercent: Double
    ) {
#if os(iOS) && !targetEnvironment(simulator)
        let message: [String: Any] = [
            "type": "saunaLog.configuration",
            "presets": presets,
            "selectedPresetSeconds": selectedPresetSeconds,
            "temperatureUnit": temperatureUnit.rawValue,
            "saunaTemperatureCelsius": saunaTemperatureCelsius,
            "saunaHumidityPercent": saunaHumidityPercent,
            "steamTemperatureCelsius": steamTemperatureCelsius,
            "steamHumidityPercent": steamHumidityPercent
        ]
        queue(message)
#else
        _ = presets
        _ = selectedPresetSeconds
        _ = temperatureUnit
        _ = saunaTemperatureCelsius
        _ = saunaHumidityPercent
        _ = steamTemperatureCelsius
        _ = steamHumidityPercent
#endif
    }

#if os(iOS) && !targetEnvironment(simulator)
    private func saveDevices(_ devices: [IQDevice]) {
        guard let data = try? NSKeyedArchiver.archivedData(
            withRootObject: devices,
            requiringSecureCoding: true
        ) else { return }
        UserDefaults.standard.set(data, forKey: Keys.devices)
    }

    private func restoreDevices() {
        guard let data = UserDefaults.standard.data(forKey: Keys.devices),
              let restored = try? NSKeyedUnarchiver.unarchivedObject(
                ofClasses: [NSArray.self, IQDevice.self],
                from: data
              ) as? [IQDevice],
              !restored.isEmpty else {
            hasSelectedDevice = false
            return
        }

        register(restored)
    }

    private func registerAppMessages(for device: IQDevice) {
        let app = IQApp(uuid: Self.appUUID, store: Self.storeUUID, device: device)
        connectIQ.register(forAppMessages: app, delegate: self)
    }

    private var preferredDevice: IQDevice? {
        devices.first(where: { deviceStatuses[$0.uuid.uuidString] == .connected }) ?? devices.first
    }

    private func register(_ selected: [IQDevice]) {
        registrationGeneration = UUID()
        connectIQ.unregister(forAllDeviceEvents: self)
        connectIQ.unregister(forAllAppMessages: self)
        retryTasks.values.forEach { $0.cancel() }
        retryTasks.removeAll()
        readyDevices.removeAll()
        activationConfirmedDevices.removeAll()
        sendingDevices.removeAll()
        pendingMessages.removeAll()
        deviceStatuses.removeAll()
        deviceInstallation.removeAll()
        devices = selected
        saveDevices(selected)
        for device in selected {
            let key = device.uuid.uuidString
            connectIQ.register(forDeviceEvents: device, delegate: self)
            registerAppMessages(for: device)
            deviceStatuses[key] = connectIQ.getDeviceStatus(device)
            pendingMessages[key] = latestMessages
        }
        publishDeviceState()
    }

    private func publishDeviceState() {
        isAvailable = devices.contains { readyDevices.contains($0.uuid.uuidString) }
        isAppInstalled = devices.contains { deviceInstallation[$0.uuid.uuidString] == true }
        hasSelectedDevice = !devices.isEmpty
        deviceName = devices.map(\.friendlyName).joined(separator: ", ")
    }

    private func queue(_ message: [String: Any]) {
        guard let type = message["type"] as? String else { return }
        latestMessages[type] = message
        for device in devices {
            let key = device.uuid.uuidString
            pendingMessages[key, default: [:]][type] = message
            retryCounts[key] = 0
            flushMessages(for: device)
        }
    }

    private func flushMessages(for device: IQDevice) {
        let key = device.uuid.uuidString
        guard readyDevices.contains(key), !sendingDevices.contains(key),
              let messages = pendingMessages[key],
              let type = messages.keys.sorted().first,
              let message = messages[type] else { return }
        pendingMessages[key]?.removeValue(forKey: type)
        sendingDevices.insert(key)
        let generation = registrationGeneration
        let app = IQApp(uuid: Self.appUUID, store: Self.storeUUID, device: device)
        connectIQ.sendMessage(message, to: app, progress: nil) { [weak self] result in
            Task { @MainActor [weak self] in
                guard let self, self.registrationGeneration == generation else { return }
                self.sendingDevices.remove(key)
                DiagnosticLog.shared.record("Garmin message \(type) result \(result.rawValue)")
                Self.logger.info("Garmin message \(type, privacy: .public) result \(result.rawValue)")
                if result == .success {
                    self.retryCounts[key] = 0
                    self.deviceInstallation[key] = true
                    self.publishDeviceState()
                    if self.pendingMessages[key]?.isEmpty == true && !self.activationConfirmedDevices.contains(key) {
                        self.connectionMessage = L10n.string("garmin.status.sent")
                    }
                    self.flushMessages(for: device)
                } else {
                    // Keep the newest configuration if it changed during transfer.
                    if self.pendingMessages[key]?[type] == nil {
                        self.pendingMessages[key, default: [:]][type] = message
                    }
                    self.connectionMessage = L10n.string("garmin.status.retry")
                    let attempts = self.retryCounts[key, default: 0]
                    guard attempts < 3 else { return }
                    self.retryCounts[key] = attempts + 1
                    self.retryTasks[key]?.cancel()
                    self.retryTasks[key] = Task { @MainActor [weak self] in
                        try? await Task.sleep(for: .seconds(2 * (attempts + 1)))
                        guard !Task.isCancelled else { return }
                        self?.flushMessages(for: device)
                    }
                }
            }
        }
    }
#endif

#if os(iOS) && !targetEnvironment(simulator)
    private func refreshAppStatus(for device: IQDevice) {
        let key = device.uuid.uuidString
        let app = IQApp(uuid: Self.appUUID, store: Self.storeUUID, device: device)
        connectIQ.getAppStatus(app) { [weak self] status in
            guard let status else { return }
            let installed = status.isInstalled
            Task { @MainActor [weak self] in
                self?.deviceInstallation[key] = installed
                self?.publishDeviceState()
            }
        }
    }
#endif
}

#if os(iOS) && !targetEnvironment(simulator)
extension GarminCompanionManager: IQDeviceEventDelegate, IQAppMessageDelegate, IQUIOverrideDelegate {
    nonisolated public func needsToInstallConnectMobile() {
        Task { @MainActor [weak self] in
            DiagnosticLog.shared.record("Garmin Connect is not installed")
            self?.connectionMessage = L10n.string("garmin.status.install_connect")
        }
    }

    nonisolated public func deviceStatusChanged(_ device: IQDevice, status: IQDeviceStatus) {
        Task { @MainActor [weak self] in self?.handleDeviceStatus(device, status: status) }
    }

    private func handleDeviceStatus(_ device: IQDevice, status: IQDeviceStatus) {
        DiagnosticLog.shared.record("Garmin Bluetooth status \(status.rawValue)")
        let key = device.uuid.uuidString
        deviceStatuses[key] = status
        if status != .connected {
            readyDevices.remove(key)
            connectionMessage = L10n.string("garmin.status.disconnected")
        }
        publishDeviceState()
    }

    nonisolated public func deviceCharacteristicsDiscovered(_ device: IQDevice) {
        Task { @MainActor [weak self] in self?.handleCharacteristicsDiscovered(device) }
    }

    private func handleCharacteristicsDiscovered(_ device: IQDevice) {
        DiagnosticLog.shared.record("Garmin Bluetooth services ready")
        let key = device.uuid.uuidString
        Self.logger.info("Garmin Bluetooth characteristics ready")
        readyDevices.insert(key)
        retryCounts[key] = 0
        pendingMessages[key] = latestMessages
        refreshAppStatus(for: device)
        flushMessages(for: device)
    }

    nonisolated public func receivedMessage(_ message: Any, from app: IQApp) {
        Task { @MainActor [weak self] in self?.handleMessage(message, from: app) }
    }

    private func handleMessage(_ message: Any, from app: IQApp) {
        DiagnosticLog.shared.record("Garmin app message received")
        guard let payload = message as? [String: Any] else { return }
        if payload["type"] as? String == "saunaLog.activation", payload["authorized"] as? Bool == true {
            activationConfirmedDevices.insert(app.device.uuid.uuidString)
            DiagnosticLog.shared.record("Garmin watch confirmed activation")
            connectionMessage = L10n.string("garmin.status.activated")
            return
        }
        guard payload["type"] as? String == "saunaLog.session",
              let sourceID = payload["sourceId"] as? String,
              let heatSession = decodeSession(payload) else { return }

        var receivedIDs = UserDefaults.standard.stringArray(forKey: Keys.receivedSessionIDs) ?? []
        guard !receivedIDs.contains(sourceID) else { return }
        receivedIDs.append(sourceID)
        UserDefaults.standard.set(Array(receivedIDs.suffix(200)), forKey: Keys.receivedSessionIDs)

        let reportedSessionsCompleted = (payload["trialSessionsCompleted"] as? NSNumber)?.intValue
        Task { @MainActor [weak self] in
            self?.onSessionReceived?(heatSession, reportedSessionsCompleted)
        }
    }

    private func decodeSession(_ payload: [String: Any]) -> HeatSession? {
        func number(_ key: String) -> Double? {
            if let value = payload[key] as? Double { return value }
            if let value = payload[key] as? Int { return Double(value) }
            if let value = payload[key] as? NSNumber { return value.doubleValue }
            return nil
        }

        guard let activityRaw = payload["activityType"] as? String,
              let activityType = HeatActivityType(rawValue: activityRaw),
              let start = number("startTime"),
              let end = number("endTime"),
              let planned = number("plannedDurationSeconds") else { return nil }

        return HeatSession(
            activityType: activityType,
            startDate: Date(timeIntervalSince1970: start),
            endDate: Date(timeIntervalSince1970: end),
            hadColdShower: payload["hadColdShower"] as? Bool ?? false,
            plannedDurationSeconds: Int(planned),
            averageHeartRate: number("averageHeartRate") ?? 0,
            maxHeartRate: number("maxHeartRate") ?? 0,
            activeCalories: number("activeCalories") ?? 0,
            totalCalories: number("totalCalories") ?? 0,
            temperatureCelsius: number("temperatureCelsius"),
            humidityPercent: number("humidityPercent"),
            environmentWasDefault: payload["environmentWasDefault"] as? Bool
        )
    }
}
#endif
