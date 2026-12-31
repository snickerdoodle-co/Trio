import AccuChekKit
import Combine
import EversenseKit
import Foundation
import G6SensorCore
import G6SensorKit
import G7SensorKit
import LibreLoop
import LibreTransmitter
import LoopKit
import LoopKitUI
import SyaiKit

final class PluginSource: GlucoseSource {
    private let processQueue = DispatchQueue(label: "CGMPluginSource.processQueue")
    private let glucoseStorage: GlucoseStorage!
    private let deviceLogStore: DeviceLogStore
    var glucoseManager: FetchGlucoseManager?

    let cgmDisplayState = CurrentValueSubject<CgmDisplayState?, Never>(nil)
    let cgmProgressHighlight = CurrentValueSubject<DeviceLifecycleProgress?, Never>(nil)

    var cgmManager: CGMManagerUI? {
        didSet { publishCGMStatus() }
    }

    var cgmHasValidSensorSession: Bool = false

    init(glucoseStorage: GlucoseStorage, glucoseManager: FetchGlucoseManager, deviceLogStore: DeviceLogStore) {
        self.glucoseStorage = glucoseStorage
        self.deviceLogStore = deviceLogStore
        self.glucoseManager = glucoseManager

        cgmManager = glucoseManager.cgmManager
        cgmManager?.cgmManagerDelegate = self
        // didSet doesn't fire from the defining class's own init.
        publishCGMStatus()
    }

    /// Republishes the manager's lifecycle/highlight to the subjects.
    /// Called from `cgmManager.didSet` and after delegate state updates.
    func publishCGMStatus() {
        if let highlight = cgmManager?.cgmStatusHighlight {
            cgmDisplayState.value = CgmDisplayState(
                localizedMessage: highlight.localizedMessage,
                imageName: highlight.imageName,
                status: CgmDisplayStatus.from(highlight.state)
            )
        } else {
            cgmDisplayState.value = nil
        }
        cgmProgressHighlight.value = cgmManager?.cgmLifecycleProgress
    }

    /// Function that fetches blood glucose data
    /// This function combines two data fetching mechanisms (`callBLEFetch` and `fetchIfNeeded`) into a single publisher.
    /// It returns the first non-empty result from either of the sources within a 5-minute timeout period.
    /// If no valid data is fetched within the timeout, it returns an empty array.
    ///
    /// - Parameter timer: An optional `DispatchTimer` (not used in the function but can be used to trigger fetch logic).
    /// - Returns: An `AnyPublisher` that emits an array of `BloodGlucose` values or an empty array if an error occurs or the timeout is reached.
    func fetch(_: DispatchTimer?) -> AnyPublisher<[BloodGlucose], Never> {
        fetchIfNeeded()
            .filter { !$0.isEmpty }
            .first()
            .timeout(60 * 5, scheduler: processQueue, options: nil, customError: nil)
            .replaceError(with: [])
            .eraseToAnyPublisher()
    }

    func fetchIfNeeded() -> AnyPublisher<[BloodGlucose], Never> {
        Future<[BloodGlucose], Error> { [weak self] promise in
            guard let self = self else { return }
            self.processQueue.async {
                guard let cgmManager = self.cgmManager else { return }
                cgmManager.fetchNewDataIfNeeded { _ in
                    // Ignore values returned from fetchNewDataIfNeeded since
                    // these come from share client and cause a race condition
                    // that causes the promise to complete before a CGM value
                    // has a chance to return. From looking at the code this should
                    // only impact G6 since that is the only CGM manager that will
                    // return data and only if share credentials are set
                    promise(.success([]))
                }
            }
        }
        .replaceError(with: [])
        .replaceEmpty(with: [])
        .eraseToAnyPublisher()
    }

    deinit {
        // dexcomManager.transmitter.stopScanning()
    }
}

extension PluginSource: CGMManagerDelegate {
    func deviceManager(
        _ manager: LoopKit.DeviceManager,
        logEventForDeviceIdentifier deviceIdentifier: String?,
        type: LoopKit.DeviceLogEntryType,
        message: String,
        completion: ((Error?) -> Void)?
    ) {
        deviceLogStore.log(
            managerIdentifier: manager.pluginIdentifier,
            deviceIdentifier: deviceIdentifier,
            type: type,
            message: message,
            completion: completion
        )
    }

    /// Forwards CGMManager-issued alerts into the unified `TrioAlertManager`
    /// pipeline so they get the same in-app banner + UN scheduling + history
    /// logging treatment as everything else. Used to be a no-op; on
    /// dev-libre3 / LibreLoop builds that meant CGM-issued alerts (sensor
    /// failure, signal loss, expiry, etc.) silently dropped.
    nonisolated func issueAlert(_ alert: LoopKit.Alert) {
        processQueue.async { self.glucoseManager?.trioAlertManager?.issueAlert(alert) }
    }

    nonisolated func retractAlert(identifier: LoopKit.Alert.Identifier) {
        processQueue.async { self.glucoseManager?.trioAlertManager?.retractAlert(identifier: identifier) }
    }

    /// LoopKit asks this on reconnect to avoid re-issuing an alert that's
    /// still live. `TrioAlertManager` deduplicates downstream via its own
    /// throttler and live-alert table, so answering "no" here is safe — at
    /// worst we get one duplicate banner, which the throttler suppresses.
    func doesIssuedAlertExist(identifier _: LoopKit.Alert.Identifier) async throws -> Bool {
        false
    }

    func lookupAllUnretracted(managerIdentifier _: String) async throws -> [LoopKit.PersistedAlert] {
        []
    }

    func lookupAllUnacknowledgedUnretracted(managerIdentifier _: String) async throws -> [LoopKit.PersistedAlert] {
        []
    }

    /// LoopKit calls this when a manager itself decides an alert is no
    /// longer relevant. Mirror the action on our pipeline so the in-app
    /// banner, scheduled UN, and history all clear.
    nonisolated func recordRetractedAlert(_ alert: LoopKit.Alert, at _: Date) async throws {
        processQueue.async { self.glucoseManager?.trioAlertManager?.retractAlert(identifier: alert.identifier) }
    }

    /// Not yet: the watch reads the G7 with its own reader (G7Direct, and untethered mode), and `WatchCGMHost` would be
    /// a second one on the same sensor. Hides the G7's Read on Apple Watch.
    func supportsWatchDirectRead(for _: CGMManager) -> Bool { false }

    func cgmManagerWantsDeletion(_ manager: CGMManager) async {
        info(.cgm, "CGM \(manager.pluginIdentifier) requested removal")
        await glucoseManager?.deleteGlucoseSource()
    }

    func cgmManager(_ manager: CGMManager, hasNew readingResult: CGMReadingResult) {
        processQueue.async { [weak self] in
            guard let self = self else { return }

            dispatchPrecondition(condition: .onQueue(self.processQueue))

            switch self.readCGMResult(readingResult: readingResult) {
            case let .success(glucose):
                self.glucoseManager?.newGlucoseFromCgmManager(newGlucose: glucose)
            case let .failure(error):
                debug(.cgm, "CGM reading not usable: \(error.localizedDescription)")
                // the sensor sent a value it marks unreliable: shown greyed, never used
                if UnsureGlucoseStore.isEnabled,
                   let source = manager as? UnreliableReadingSource,
                   let reading = source.latestUnreliableReading
                {
                    UnsureGlucoseStore.shared.add(reading)
                    debug(.cgm, "Reading \(reading.mgdl) mg/dL marked unreliable by the sensor: shown with a warning, not used")
                }
            }

            // Jonas Björkert's patch (bjorkert/Trio patches/unreliable_glucose_upload.patch): the G7's unreliable
            // readings, live and backfilled, to Nightscout for LoopFollow
            if let g7 = manager as? G7CGMManager {
                let unreliable = g7.takeUnreliableReadings()
                if !unreliable.isEmpty, let settings = self.glucoseManager?.settingsManager?.settings,
                   settings.isUploadEnabled, settings.uploadGlucose
                {
                    UnreliableGlucoseUploader.upload(unreliable.map { (date: $0.date, mgdl: Int($0.glucose)) })
                }
            }

            self.glucoseManager?.reportCGMSensorObservation(self.currentSensorObservation())

            self.publishCGMStatus()
        }
    }

    func cgmManager(_: LoopKit.CGMManager, hasNew events: [LoopKit.PersistedCgmEvent]) {
        processQueue.async { [weak self] in
            guard let self = self else { return }

            dispatchPrecondition(condition: .onQueue(self.processQueue))

            // TODO: Events in APS ?
            // currently only display in log the date of the event
            events.forEach { event in
                debug(.cgm, "CGM event \(event.type) at \(event.date)")

                if event.type == .sensorStart {
                    info(.cgm, "Sensor started")
                    self.glucoseManager?.removeCalibrations()
                    self.glucoseManager?.startCGMSensorSession(startedAt: event.date)
                    // A new sensor resets the UKF's learned noise, as AAPS does on a sensor change
                    BaseFetchGlucoseManager.notifySensorChange()
                }
            }
        }
    }

    func startDateToFilterNewData(for _: CGMManager) async -> Date? {
        await processQueue.perform { self.glucoseStorage.lastGlucoseDate() }
    }

    func cgmManagerDidUpdateState(_ cgmManager: CGMManager) {
        processQueue.async { [weak self] in
            guard let self = self else { return }

            dispatchPrecondition(condition: .onQueue(self.processQueue))

            guard let fetchGlucoseManager = self.glucoseManager else {
                debug(.cgm, "CGM state update ignored: no glucose manager")
                return
            }
            if let g7 = cgmManager as? G7CGMManager {
                let readings = g7.takeNextSensorReadings()
                let settings = fetchGlucoseManager.settingsManager.settings
                if !readings.isEmpty, settings.isUploadEnabled, settings.uploadGlucose {
                    NextSensorGlucoseUploader.upload(readings.map { (date: $0.date, mgdl: Int($0.glucose)) })
                }
            }

            // Adjust app-specific NS Upload setting value when CGM setting is changed
            fetchGlucoseManager.settingsManager.settings.uploadGlucose = cgmManager.shouldSyncToRemoteService

            fetchGlucoseManager.updateGlucoseSource(
                cgmGlucoseSourceType: fetchGlucoseManager.settingsManager.settings.cgm,
                cgmGlucosePluginId: fetchGlucoseManager.settingsManager.settings.cgmPluginIdentifier,
                newManager: cgmManager as? CGMManagerUI
            )

            self.publishCGMStatus()
        }
    }

    func credentialStoragePrefix(for _: CGMManager) -> String {
        // return string unique to this instance of the CGMManager
        UUID().uuidString
    }

    func cgmManager(_: CGMManager, didUpdate status: CGMManagerStatus) {
        debug(.cgm, "CGM status: valid sensor session \(status.hasValidSensorSession)")
        processQueue.async { [weak self] in
            guard let self = self else { return }

            dispatchPrecondition(condition: .onQueue(self.processQueue))

            if self.cgmHasValidSensorSession != status.hasValidSensorSession {
                info(.cgm, status.hasValidSensorSession ? "Sensor session started" : "Sensor session ended")
                self.cgmHasValidSensorSession = status.hasValidSensorSession
            }
        }
    }

    // The live reading carries the sensor state; a backfill's .newData says nothing about it.
    private func currentSensorObservation() -> CGMSensorObservation {
        if let cgmTransmitterManager = cgmManager as? G7CGMManager {
            return cgmTransmitterManager.latestReading?.algorithmState.observation ?? .unavailable
        } else if let cgmTransmitterManager = cgmManager as? G6SensorKit.G6CGMManager {
            return cgmTransmitterManager.state.algorithmStateRawValue.map {
                CalibrationState(rawValue: $0).observation
            } ?? .unavailable
        }
        return .unavailable
    }

    private func readCGMResult(readingResult: CGMReadingResult) -> Result<[BloodGlucose], Error> {
        if glucoseManager?.glucoseSource == nil {
            debug(.cgm, "CGM reading received with no glucose source set")
        }

        switch readingResult {
        case let .newData(values):

            var sensorActivatedAt: Date?
            var sensorStartDate: Date?
            var sensorTransmitterID: String?

            /// SAGE
            if let cgmTransmitterManager = cgmManager as? LibreTransmitterManagerV3 {
                let sensorInfo = cgmTransmitterManager.sensorInfoObservable
                sensorActivatedAt = sensorInfo.activatedAt
                sensorStartDate = sensorInfo.activatedAt
                sensorTransmitterID = sensorInfo.sensorSerial
            } else if let cgmTransmitterManager = cgmManager as? G6SensorKit.G6CGMManager {
                sensorActivatedAt = cgmTransmitterManager.state.transmitterStartDate
                sensorStartDate = cgmTransmitterManager.state.sensorStartDate
                sensorTransmitterID = cgmTransmitterManager.state.transmitterID
            } else if let cgmTransmitterManager = cgmManager as? G7CGMManager {
                sensorActivatedAt = cgmTransmitterManager.sensorActivatedAt
                sensorStartDate = cgmTransmitterManager.sensorActivatedAt
                sensorTransmitterID = cgmTransmitterManager.sensorName
            } else if let cgmTransmitterManager = cgmManager as? LibreLoopCGMManager {
                sensorActivatedAt = cgmTransmitterManager.state.activatedAt
                sensorStartDate = cgmTransmitterManager.state.activatedAt
                sensorTransmitterID = cgmTransmitterManager.state.sensorSerial
            } else if let cgmTransmitterManager = cgmManager as? AccuChekCgmManager {
                sensorActivatedAt = cgmTransmitterManager.state.cgmStartTime
                sensorStartDate = cgmTransmitterManager.state.cgmStartTime
                sensorTransmitterID = cgmTransmitterManager.state.sensorInfo?.serialNumber
            } else if let cgmTransmitterManager = cgmManager as? EversenseCGMManager {
                sensorActivatedAt = cgmTransmitterManager.state.activatedAt
                sensorStartDate = cgmTransmitterManager.state.activatedAt
                sensorTransmitterID = cgmTransmitterManager.state.bleNameString
            } else if let cgmTransmitterManager = cgmManager as? SyaiCGMManager {
                sensorActivatedAt = cgmTransmitterManager.state.activatedAt
                sensorStartDate = cgmTransmitterManager.state.activatedAt
                sensorTransmitterID = cgmTransmitterManager.state.mac
            }

            // isDisplayOnly means "shifted for visual consistency after calibration"
            // (LoopKit), not "unsafe to dose"; drivers withhold sensor-reported faults.
            let bloodGlucose = values.compactMap { newGlucoseSample -> BloodGlucose? in
                if newGlucoseSample.isDisplayOnly {
                    debug(.cgm, "Display-only reading at \(newGlucoseSample.date), storing it")
                }

                let quantity = newGlucoseSample.quantity

                let value = Int(quantity.doubleValue(for: .milligramsPerDeciliter))

                if newGlucoseSample.wasUserEntered {
                    // Store the calibration for the sensor as manual glucose
                    return BloodGlucose(
                        id: UUID().uuidString,
                        mbg: value,
                        date: Decimal(Int(newGlucoseSample.date.timeIntervalSince1970 * 1000)),
                        dateString: newGlucoseSample.date,
                        filtered: nil,
                        noise: nil,
                        glucose: value,
                        type: "mbg",
                        activationDate: sensorActivatedAt,
                        sessionStartDate: sensorStartDate,
                        transmitterID: sensorTransmitterID
                    )
                }

                return BloodGlucose(
                    id: UUID().uuidString,
                    sgv: value,
                    direction: .init(trendType: newGlucoseSample.trend),
                    date: Decimal(Int(newGlucoseSample.date.timeIntervalSince1970 * 1000)),
                    dateString: newGlucoseSample.date,
                    unfiltered: Decimal(value),
                    filtered: nil,
                    noise: nil,
                    glucose: value,
                    type: "sgv",
                    activationDate: sensorActivatedAt,
                    sessionStartDate: sensorStartDate,
                    transmitterID: sensorTransmitterID
                )
            }
            return .success(bloodGlucose)
        case .unreliableData:
            // loopManager.receivedUnreliableCGMReading()
            return .failure(GlucoseDataError.unreliableData)
        case .noData:
            return .failure(GlucoseDataError.noData)
        case let .error(error):
            return .failure(error)
        }
    }
}

/// Uploads the readings of a G7 waiting to take over as "Next Sensor Glucose" treatments, which LoopFollow draws as a
/// second curve. Trio itself never stores or uses them.
enum NextSensorGlucoseUploader {
    private static let uploadedKey = "trio.nextSensorGlucoseUploadedDates"
    private static let remembered: TimeInterval = 24 * 60 * 60
    /// The sensor's clock is re-derived on each launch, so the same reading can move by a few seconds.
    private static let sameReading: TimeInterval = 120

    private struct Treatment: Encodable {
        let eventType = "Next Sensor Glucose"
        let enteredBy = "Trio"
        let glucoseType = "Sensor"
        let units = "mg/dl"
        let glucose: Int
        let created_at: String
    }

    /// Called on PluginSource's process queue only.
    static func upload(_ readings: [(date: Date, mgdl: Int)]) {
        let cutoff = Date().addingTimeInterval(-remembered).timeIntervalSince1970
        var uploaded = (UserDefaults.standard.array(forKey: uploadedKey) as? [Double] ?? []).filter { $0 > cutoff }

        var fresh: [(date: Date, mgdl: Int)] = []
        for reading in readings.sorted(by: { $0.date < $1.date }) {
            let seconds = reading.date.timeIntervalSince1970
            guard seconds > cutoff, !uploaded.contains(where: { abs($0 - seconds) < sameReading }) else { continue }
            uploaded.append(seconds)
            fresh.append(reading)
        }
        UserDefaults.standard.set(uploaded, forKey: uploadedKey)
        guard !fresh.isEmpty else { return }

        let keychain = BaseKeychain()
        guard let urlString = keychain.getValue(String.self, forKey: NightscoutConfig.Config.urlKey),
              let url = URL(string: urlString),
              let secret = keychain.getValue(String.self, forKey: NightscoutConfig.Config.secretKey)
        else { return }

        let formatter = ISO8601DateFormatter()
        let treatments = fresh.map { Treatment(glucose: $0.mgdl, created_at: formatter.string(from: $0.date)) }

        Task.detached(priority: .utility) {
            do {
                var request = URLRequest(url: url.appendingPathComponent("api/v1/treatments.json"))
                request.httpMethod = "POST"
                request.timeoutInterval = 30
                request.addValue("application/json", forHTTPHeaderField: "Content-Type")
                request.addValue(secret.sha1(), forHTTPHeaderField: "api-secret")
                request.httpBody = try JSONEncoder().encode(treatments)
                let (_, response) = try await URLSession.shared.data(for: request)
                guard let http = response as? HTTPURLResponse, 200 ..< 300 ~= http.statusCode else {
                    throw URLError(.badServerResponse)
                }
                debug(.nightscout, "Uploaded \(treatments.count) next sensor readings")
            } catch {
                debug(.nightscout, "Next sensor reading upload failed: \(error.localizedDescription)")
            }
        }
    }
}

extension PluginSource {
    func sourceInfo() -> [String: Any]? {
        [GlucoseSourceKey.description.rawValue: "Plugin CGM source"]
    }
}

/// A reading the sensor itself marks unreliable ("Brief sensor issue", 5 November: about 75 minutes of a workout
/// for the third tester, with values that followed the trend). Never stored, looped on, alarmed on, uploaded or sent
/// to Health: Home shows it greyed with a warning sign and the chart as hollow orange dots, so a workout isn't spent
/// without any idea where glucose is going. Asked for by the first tester.
struct UnsureGlucose: Codable, Equatable {
    let date: Date
    let mgdl: Int
}

/// A CGM whose sensor can send a value it marks unreliable, which the CGM then reports as not usable. Everything that
/// shows such readings (Home, chart, watch, Nightscout) goes through this, so another CGM joins by conforming; the
/// setting appears for every CGM that does.
protocol UnreliableReadingSource {
    /// The value behind the CGM's latest "not usable" result, when the sensor still sent one; nil otherwise.
    var latestUnreliableReading: UnsureGlucose? { get }
}

/// Dexcom G7, ONE+ and Stelo, all through G7SensorKit: the sensor's algorithm state says whether its value is reliable.
extension G7CGMManager: UnreliableReadingSource {
    var latestUnreliableReading: UnsureGlucose? {
        guard let message = latestReading, !message.hasReliableGlucose,
              let glucose = message.glucose, let date = latestReadingTimestamp
        else { return nil }
        return UnsureGlucose(date: date, mgdl: Int(glucose))
    }
}

final class UnsureGlucoseStore: ObservableObject {
    static let shared = UnsureGlucoseStore()

    /// Kept as long as the chart reaches back.
    static let keep: TimeInterval = 24 * 60 * 60
    /// Shown on Home and the watch while this fresh, as a reliable reading would be.
    static let freshFor: TimeInterval = 12 * 60

    /// The flagged readings, oldest first; kept across restarts and new builds.
    @Published private(set) var readings: [UnsureGlucose] = [] {
        didSet {
            if let data = try? JSONEncoder().encode(readings) { UserDefaults.standard.set(data, forKey: Self.storageKey) }
            snapshotLock.withLock { snapshotStorage = readings }
        }
    }

    /// The readings for the watch's state, built off the main thread.
    var snapshot: [UnsureGlucose] { snapshotLock.withLock { snapshotStorage } }
    private let snapshotLock = NSLock()
    private var snapshotStorage: [UnsureGlucose] = []

    private static let storageKey = "trio.unsureGlucose"

    /// "Show Unreliable Sensor Readings" on the CGM page; off unless turned on. Off, none are kept, shown or uploaded,
    /// and the watch, told with every state update, shows none of its own either.
    static let enabledKey = "trio.showUnreliableReadings"
    /// Before 11 November the setting was "Show Unreliable G7 Readings" under this key; its value carries over once.
    private static let oldEnabledKey = "trio.showUnreliableG7"
    static var isEnabled: Bool {
        let defaults = UserDefaults.standard
        if defaults.object(forKey: enabledKey) == nil, let old = defaults.object(forKey: oldEnabledKey) as? Bool {
            defaults.set(old, forKey: enabledKey)
            defaults.removeObject(forKey: oldEnabledKey)
        }
        return defaults.bool(forKey: enabledKey)
    }

    /// Turning it off drops what is kept; either way the empty set tells the watch at once.
    func setEnabled(_ on: Bool) {
        UserDefaults.standard.set(on, forKey: Self.enabledKey)
        DispatchQueue.main.async { self.readings = [] }
    }

    init() {
        // a new sensor's readings count from after the old one's last, an unreliable one included
        CGMSensorHandover.latestOtherReading = { UnsureGlucoseStore.shared.latest?.date }
        guard Self.isEnabled else {
            UserDefaults.standard.removeObject(forKey: Self.storageKey)
            return
        }
        if let data = UserDefaults.standard.data(forKey: Self.storageKey),
           let saved = try? JSONDecoder().decode([UnsureGlucose].self, from: data)
        {
            let now = Date()
            readings = saved.filter { now.timeIntervalSince($0.date) < Self.keep }
            // an initializer's own assignment calls no didSet
            snapshotStorage = readings
        }
    }

    var latest: UnsureGlucose? { readings.last }

    /// The newest flagged reading while fresh and newer than the newest reliable one.
    func current(after reliable: Date?, now: Date = Date()) -> UnsureGlucose? {
        // `>` before `<`: SwiftFormat 0.47 read "< Self.freshFor, latest.date > (" as generic brackets and broke the line
        guard let latest, latest.date > reliable ?? .distantPast,
              now.timeIntervalSince(latest.date) < Self.freshFor
        else { return nil }
        return latest
    }

    func add(_ reading: UnsureGlucose) {
        guard Self.isEnabled else { return }
        DispatchQueue.main.async {
            guard !self.readings.contains(where: { abs($0.date.timeIntervalSince(reading.date)) < 60 }) else { return }
            let now = Date()
            self.readings = (self.readings + [reading])
                .filter { now.timeIntervalSince($0.date) < Self.keep }
                .sorted { $0.date < $1.date }
        }
    }
}

/// Uploads the G7 readings the sensor marks unreliable, live and backfilled, as "Unreliable Glucose" treatments, which
/// LoopFollow shows as hollow orange dots. Trio itself never stores, shows or uses them.
enum UnreliableGlucoseUploader {
    private static let uploadedKey = "trio.unreliableGlucoseUploadedDates"
    private static let remembered: TimeInterval = 24 * 60 * 60

    private struct Treatment: Encodable {
        let eventType = "Unreliable Glucose"
        let enteredBy = "Trio"
        let glucoseType = "Sensor"
        let units = "mg/dl"
        let glucose: Int
        let notes: String
        let created_at: String
    }

    /// Called on PluginSource's process queue only.
    static func upload(_ readings: [(date: Date, mgdl: Int)]) {
        let cutoff = Date().addingTimeInterval(-remembered).timeIntervalSince1970
        var uploaded = Set((UserDefaults.standard.array(forKey: uploadedKey) as? [Double] ?? []).filter { $0 > cutoff })

        var fresh: [(date: Date, mgdl: Int)] = []
        for reading in readings.sorted(by: { $0.date < $1.date }) {
            let seconds = reading.date.timeIntervalSince1970.rounded()
            guard seconds > cutoff, uploaded.insert(seconds).inserted else { continue }
            fresh.append(reading)
        }
        UserDefaults.standard.set(Array(uploaded), forKey: uploadedKey)
        guard !fresh.isEmpty else { return }

        let keychain = BaseKeychain()
        guard let urlString = keychain.getValue(String.self, forKey: NightscoutConfig.Config.urlKey),
              let url = URL(string: urlString),
              let secret = keychain.getValue(String.self, forKey: NightscoutConfig.Config.secretKey)
        else {
            debug(.nightscout, "Unreliable G7 readings not uploaded: Nightscout is not configured")
            return
        }

        let formatter = ISO8601DateFormatter()
        let treatments = fresh.map {
            Treatment(
                glucose: $0.mgdl,
                notes: "Unreliable reading (sensor issue): \($0.mgdl) mg/dL",
                created_at: formatter.string(from: $0.date)
            )
        }
        let summary = fresh.map { "\($0.mgdl)" }.joined(separator: ", ")

        Task.detached(priority: .utility) {
            do {
                var request = URLRequest(url: url.appendingPathComponent("api/v1/treatments.json"))
                request.httpMethod = "POST"
                request.timeoutInterval = 30
                request.addValue("application/json", forHTTPHeaderField: "Content-Type")
                request.addValue(secret.sha1(), forHTTPHeaderField: "api-secret")
                request.httpBody = try JSONEncoder().encode(treatments)
                let (_, response) = try await URLSession.shared.data(for: request)
                guard let http = response as? HTTPURLResponse, 200 ..< 300 ~= http.statusCode else {
                    throw URLError(.badServerResponse)
                }
                debug(.nightscout, "Uploaded unreliable G7 readings: \(summary) mg/dL")
            } catch {
                debug(.nightscout, "Unreliable G7 reading upload failed: \(error.localizedDescription)")
            }
        }
    }
}
