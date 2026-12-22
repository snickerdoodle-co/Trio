import Foundation
import UserNotifications
import WatchKit

/// The phone's glucose alarms, sounded on the watch for its own readings: only while the phone's readings have stopped
/// coming (`WatchState.phoneReadingsAreFresh`), since the phone alarms on every reading it has. Thresholds are the
/// phone's alarms (`WatchGlucoseRange`).
@MainActor final class WatchAlarms {
    static let shared = WatchAlarms()

    /// Every watch notification's identifier starts with it, so they show with Trio open on the wrist too.
    static let notificationPrefix = "trio.watch."
    /// Safety alarms that bypass Silent Mode when Critical Alerts are on.
    static let criticalKinds: Set<String> = ["urgentLow"]

    private var lastAlarm: [String: Date] = [:]

    func check(own readings: [BloodGlucose], now: Date = Date()) {
        let state = WatchState.shared
        let phoneNewest = state.phoneNewestReading ?? .distantPast
        guard !state.phoneReadingsAreFresh(at: now),
              let latest = readings.max(by: { $0.dateString < $1.dateString }),
              latest.dateString > phoneNewest.addingTimeInterval(60),
              now.timeIntervalSince(latest.dateString) < 12 * 60,
              let value = latest.glucose ?? latest.sgv
        else { return }
        let range = state.glucoseRange
        let mgdl = Decimal(value)
        let formatted = range.isMmol ? "\(mgdl.formatted(for: .mmolL)) mmol/L" : "\(value) mg/dL"
        let body = [formatted, Self.arrow(latest.direction)].filter { !$0.isEmpty }.joined(separator: " ")
        if mgdl <= range.urgentLowAlarm {
            alarm("urgentLow", title: String(localized: "Urgent Low"), body: body, every: 5 * 60)
        } else if let low = range.lowAlarm, mgdl <= low {
            alarm("low", title: String(localized: "Low Glucose"), body: body, every: 15 * 60)
        } else if let high = range.highAlarm, mgdl >= high,
                  !checkStrongHigh(mgdl: Double(value), at: latest.dateString, direction: latest.direction, now: now)
        {
            alarm("high", title: String(localized: "High Glucose"), body: body, every: 60 * 60)
        }
    }

    // MARK: - Strong high (7 December)

    static let strongHighCategory = "trio.watch.strongHigh"
    static let strongHighGotItAction = "trio.watch.strongHigh.gotIt"
    private nonisolated static let strongHighPausedUntilKey = "watch.strongHighPausedUntil"
    nonisolated static var strongHighPausedUntil: Date {
        get { UserDefaults.standard.object(forKey: strongHighPausedUntilKey) as? Date ?? .distantPast }
        set { UserDefaults.standard.set(newValue, forKey: strongHighPausedUntilKey) }
    }

    private var lastStrongHigh: Date = .distantPast
    private var lastDidYouBolus: Date = .distantPast

    /// Glucose Alarms › Strong High Alarm on Watch is on and it is within its hours. From == Until: all day.
    func strongHighApplies(now: Date = Date()) -> Bool {
        let state = WatchState.shared
        guard state.strongHighOn else { return false }
        let parts = Calendar.current.dateComponents([.hour, .minute], from: now)
        let minute = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
        let from = state.strongHighFromMinute
        let until = state.strongHighUntilMinute
        if from == until { return true }
        return from < until ? (minute >= from && minute < until) : (minute >= from || minute < until)
    }

    /// The high threshold the strong alarm goes by: the phone's high alarm, else the top of the range.
    var strongHighThresholdMgDL: Double {
        let range = WatchState.shared.glucoseRange
        return NSDecimalNumber(decimal: range.highAlarm ?? range.high).doubleValue
    }

    /// On every reading, the phone's or the watch's, in or out of watch mode. Firm taps every 15 minutes while
    /// glucose is at or above the high alarm and not falling, until Got it pauses it for an hour. Returns true when it
    /// stands in for the normal high alarm (on and within its hours, high and not falling), so that one stays quiet.
    @discardableResult func checkStrongHigh(
        mgdl: Double,
        at date: Date,
        direction: BloodGlucose.Direction?,
        now: Date = Date()
    ) -> Bool {
        guard strongHighApplies(now: now), now.timeIntervalSince(date) < 12 * 60,
              mgdl >= strongHighThresholdMgDL
        else { return false }
        let falling: Set<BloodGlucose.Direction> = [.fortyFiveDown, .singleDown, .doubleDown, .tripleDown]
        if let direction, falling.contains(direction) { return false }
        guard Self.strongHighPausedUntil <= now, WatchState.shared.snoozeUntilDate <= now else { return true }
        guard lastStrongHigh.addingTimeInterval(15 * 60 - 30) < now else { return true }
        lastStrongHigh = now
        let range = WatchState.shared.glucoseRange
        let shown = range.isMmol ? String(format: "%.1f mmol/L", mgdl * 0.0555) : "\(Int(mgdl.rounded())) mg/dL"
        let body = [shown, Self.arrow(direction)].filter { !$0.isEmpty }.joined(separator: " ")
        notify(
            id: Self.notificationPrefix + "strongHigh",
            title: String(localized: "Still High"),
            body: body + " · " + String(localized: "Check Trio: bolus, carbs, or the pod site?"),
            category: Self.strongHighCategory,
            timeSensitive: true
        )
        UntetheredWatchManager.playAlarmTaps("strongHigh")
        WatchLogger.shared.info(.data, "Watch alarm: strong high \(body)")
        Task { await WatchLogger.shared.log("⌚️ Strong high alarm: \(body)", force: true) }
        return true
    }

    /// Watch mode only, where the watch knows the boluses: a rise of 3 mmol/L (54 mg/dL) or more within the last hour
    /// to above the range, with no bolus and no carbs in the last 90 minutes. At most every 2 hours, within the strong
    /// high alarm's hours.
    func checkDidYouBolus(rise: Double, nowMgDL: Double, now: Date = Date()) {
        guard strongHighApplies(now: now), rise >= 54,
              nowMgDL >= NSDecimalNumber(decimal: WatchState.shared.glucoseRange.high).doubleValue,
              WatchState.shared.snoozeUntilDate <= now, Self.strongHighPausedUntil <= now,
              lastDidYouBolus.addingTimeInterval(2 * 60 * 60) < now
        else { return }
        lastDidYouBolus = now
        let range = WatchState.shared.glucoseRange
        let shown = range.isMmol ? String(format: "%.1f mmol/L", rise * 0.0555) : "\(Int(rise.rounded())) mg/dL"
        notify(
            id: Self.notificationPrefix + "didYouBolus",
            title: String(localized: "Did You Bolus?"),
            body: String(
                localized: "Glucose rose by \(shown) in the last hour, and no bolus or carbs were entered. If you ate, open Trio and enter the carbs."
            ),
            timeSensitive: true
        )
        UntetheredWatchManager.playAlarmTaps("high")
        Task { await WatchLogger.shared.log("⌚️ Did You Bolus? rise \(shown)", force: true) }
    }

    // MARK: - No readings, booked ahead (7 December)

    /// Booked after every reading, the watch's own or the phone's, while the watch reads the sensor and watch mode
    /// isn't running (it books its own): it sounds when no reading comes from either, also when Trio on the watch
    /// has gone to sleep or is stuck and can't sound anything itself (6 December: after a sensor change, the watch
    /// looked for the new sensor only while Trio was open, and two hours passed without a reading or an alarm).
    static let noReadingsIDs = [notificationPrefix + "noReadings", notificationPrefix + "noReadings.again1",
                                notificationPrefix + "noReadings.again2"]
    private static let noReadingsAfter: [TimeInterval] = [20 * 60, 35 * 60, 50 * 60]
    private var bookedFrom: Date = .distantPast

    func bookNoReadings(after newest: Date) {
        guard WatchState.shared.watchReadsSensor, !UntetheredWatchManager.shared.isActive else {
            cancelNoReadings()
            return
        }
        guard newest > bookedFrom else { return }
        bookedFrom = newest
        // c366: a glucose snooze doesn't hold back a sensor that stopped reading (Dan's review, finding 3)
        for (id, after) in zip(Self.noReadingsIDs, Self.noReadingsAfter) {
            let minutes = Int(after / 60)
            notify(
                id: id,
                title: String(localized: "No Sensor Readings"),
                body: String(
                    localized: "No glucose reading for \(minutes) minutes, on the watch or from the iPhone. Open Trio on the watch near the sensor: it may need to find the sensor again."
                ),
                timeSensitive: true,
                after: max(newest.addingTimeInterval(after).timeIntervalSinceNow, 1)
            )
        }
    }

    /// Watch mode books its own; Read on Apple Watch turned off.
    func cancelNoReadings() {
        guard bookedFrom != .distantPast else { return }
        bookedFrom = .distantPast
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: Self.noReadingsIDs)
    }

    // MARK: - New sensor (7 December)

    static let newSensorIDs = [notificationPrefix + "newSensor", notificationPrefix + "newSensor.again"]

    /// The phone has a new sensor: the watch may find it only while Trio is open on the wrist. Said after 3 minutes
    /// and again after 15, unless the watch's first reading of it comes first and takes both back.
    func noteNewSensorToFind() {
        let body = String(
            localized: "The iPhone has a new sensor. Open Trio on the watch near the sensor until its first reading: the watch looks for a new sensor only while Trio is open."
        )
        notify(id: Self.newSensorIDs[0], title: String(localized: "New Sensor"), body: body, timeSensitive: true, after: 3 * 60)
        notify(id: Self.newSensorIDs[1], title: String(localized: "New Sensor"), body: body, timeSensitive: true, after: 15 * 60)
        Task { await WatchLogger.shared.log("⌚️ New sensor: asked to open Trio near it", force: true) }
    }

    func clearNewSensorNotice() {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: Self.newSensorIDs)
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: Self.newSensorIDs)
    }

    static func arrow(_ direction: BloodGlucose.Direction?) -> String {
        switch direction {
        case .doubleUp: return "⇈"
        case .singleUp: return "↑"
        case .fortyFiveUp: return "↗"
        case .flat: return "→"
        case .fortyFiveDown: return "↘"
        case .singleDown: return "↓"
        case .doubleDown: return "⇊"
        default: return ""
        }
    }

    private func alarm(_ kind: String, title: String, body: String, every interval: TimeInterval) {
        guard (lastAlarm[kind] ?? .distantPast).addingTimeInterval(interval) < Date() else { return }
        guard kind != "urgentLow" || UntetheredWatchManager.urgentLowPausedUntil <= Date() else { return }
        // as on the phone: a snooze (set on either) silences all but urgent low
        let snoozedUntil = WatchState.shared.snoozeUntilDate
        guard kind == "urgentLow" || snoozedUntil <= Date() else {
            WatchLogger.shared.info(.data, "Watch alarm snoozed until \(snoozedUntil): \(title)")
            return
        }
        lastAlarm[kind] = Date()
        notify(
            id: Self.notificationPrefix + kind,
            critical: Self.criticalKinds.contains(kind),
            title: title,
            body: body,
            // the phone's snooze actions; urgent low, which no snooze silences, has Got it
            category: kind == "urgentLow" ? UntetheredWatchManager.urgentLowCategory : NotificationCategoryIdentifier.trioAlert.rawValue
        )
        // felt at once while the app runs; the notification may wait for the screen
        // watch mode's taps, which its urgent-low pause can stop; `playTaps(for:)` is dev's version without the pause
        UntetheredWatchManager.playAlarmTaps(kind)
        WatchLogger.shared.info(.data, "Watch alarm: \(title) \(body)")
    }

    /// The watch can't play the phone's alarm sounds, so the taps tell the alarms apart. Urgent low: three strong
    /// taps, a pause, again, for about 30 s or until Trio is in front (it comes back every 5 minutes while it lasts).
    /// High: two short taps. Low: one strong tap. Felt as long as watchOS keeps the app running.
    static func playTaps(for kind: String) {
        let device = WKInterfaceDevice.current()
        switch kind {
        case "urgentLow":
            Task { @MainActor in
                for burst in 0 ..< 8 {
                    if burst > 0 {
                        try? await Task.sleep(for: .milliseconds(2600))
                        // once Trio is in front the alarm has been seen
                        if WKApplication.shared().applicationState == .active { return }
                    }
                    for tap in 0 ..< 3 {
                        if tap > 0 { try? await Task.sleep(for: .milliseconds(600)) }
                        device.play(.failure)
                    }
                }
            }
        case "high":
            Task { @MainActor in
                device.play(.notification)
                try? await Task.sleep(for: .milliseconds(600))
                device.play(.notification)
            }
        default:
            device.play(.failure)
        }
    }

    func notify(
        id: String,
        critical: Bool = false,
        title: String,
        body: String,
        category: String? = nil,
        timeSensitive: Bool = false,
        after delay: TimeInterval? = nil
    ) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = critical && WatchState.shared.useCriticalAlerts ? .defaultCritical : .default
        // through Focus and kept on the screen
        if timeSensitive, !(critical && WatchState.shared.useCriticalAlerts) { content.interruptionLevel = .timeSensitive }
        if let category { content.categoryIdentifier = category }
        let trigger = delay.flatMap { $0 > 0 ? UNTimeIntervalNotificationTrigger(timeInterval: $0, repeats: false) : nil }
        UNUserNotificationCenter.current()
            .add(UNNotificationRequest(identifier: id, content: content, trigger: trigger)) { error in
                if let error { WatchLogger.shared.warning(.data, "Notification \(id) failed", error: error) }
            }
    }
}
