import Foundation

/// Checks the pump's own delivered total against the history after it comes back from the watch.
/// The pump knows how much it delivered, not when, so the difference can only be booked as "now".
enum UntetheredAudit {
    /// Below this the records explain the pump: pulse rounding and per-minute basal steps.
    static let tolerance: Decimal = 0.2

    /// The longest temp basal a pod runs: one running as a span starts began at most this long before it.
    static let longestTempBasal: TimeInterval = 12 * 60 * 60

    /// Where the history for a span from `start` begins: early enough for a temp basal or a bolus already running at
    /// the start, and never later than a day before `now`.
    static func historyStart(forSpanFrom start: Date, now: Date) -> Date {
        min(start.addingTimeInterval(-longestTempBasal), now.addingTimeInterval(-24 * 60 * 60))
    }

    enum Verdict: Equatable {
        case explained
        /// The pump delivered this much that no record explains.
        case unrecorded(Decimal)
        /// The records claim this much more than the pump delivered.
        case overstated(Decimal)
    }

    /// At a start without the phone: what the pod delivered since the standing grant's copy that its history and the
    /// schedule don't explain, the phone having dosed on after the copy went. Nil within the tolerance, or without
    /// both readings. The amount is right, its time is not: booked as now, IOB errs high and dosing low.
    static func unexplainedSinceCopy(
        copyUnits: Double?,
        copyAt: Date,
        podUnits: Double?,
        podAt: Date,
        history: [PumpHistoryEvent],
        basalProfile: [BasalProfileEntry],
        bolusDeliveryRate: Double,
        calendar: Calendar = .current
    ) -> Decimal? {
        guard let copyUnits, let podUnits, podAt > copyAt, podUnits >= copyUnits else { return nil }
        let expected = expectedDelivery(
            from: copyAt,
            to: podAt,
            history: history,
            basalProfile: basalProfile,
            bolusDeliveryRate: bolusDeliveryRate,
            calendar: calendar
        )
        guard case let .unrecorded(units) = verdict(delivered: Decimal(podUnits - copyUnits), expected: expected)
        else { return nil }
        return units
    }

    static func verdict(delivered: Decimal, expected: Decimal) -> Verdict {
        let unexplained = delivered - expected
        if unexplained > tolerance { return .unrecorded(unexplained) }
        if unexplained < -tolerance { return .overstated(-unexplained) }
        return .explained
    }

    /// What `history` (`PumpHistoryStorage.getPumpHistory`'s shape, as TDD reads it) says the pump delivered between
    /// `start` and `end`: boluses, for the part of their delivery inside the span at the pump's `bolusDeliveryRate`
    /// (units per second; 0 counts each at its start); a finalized temp basal by the total the pump reported, its pulse
    /// rounding included, in proportion where the span cuts it; otherwise basal minute by minute from running temps,
    /// suspensions and the scheduled profile.
    static func expectedDelivery(
        from start: Date,
        to end: Date,
        history: [PumpHistoryEvent],
        basalProfile: [BasalProfileEntry],
        bolusDeliveryRate: Double,
        calendar: Calendar = .current
    ) -> Decimal {
        expectedDeliveryParts(
            from: start,
            to: end,
            history: history,
            basalProfile: basalProfile,
            bolusDeliveryRate: bolusDeliveryRate,
            calendar: calendar
        ).total
    }

    /// What the records explain, by kind, for the audit's log line: a difference shows where it comes from.
    struct ExpectedParts: Equatable {
        var boluses: Decimal = 0
        /// Temps with the units the pump reported for them.
        var reportedTemps: Decimal = 0
        /// Temps without reported units, counted as rate × time.
        var unreportedTemps: Decimal = 0
        var scheduledBasal: Decimal = 0
        /// How many temps had no reported units.
        var unreportedCount = 0

        var total: Decimal { boluses + reportedTemps + unreportedTemps + scheduledBasal }
    }

    static func expectedDeliveryParts(
        from start: Date,
        to end: Date,
        history: [PumpHistoryEvent],
        basalProfile: [BasalProfileEntry],
        bolusDeliveryRate: Double,
        calendar: Calendar = .current
    ) -> ExpectedParts {
        let events = history.sorted { $0.timestamp < $1.timestamp }

        // one still running at either edge, as one the phone started just before the watch took over without it
        // insulin entered by hand (pen, syringe) never went through the pump: on 3 November a third tester's 1 U
        // entered on the phone showed as 1.03 U the pump hadn't delivered
        let boluses = events.filter {
            [.bolus, .smb].contains($0.type) && $0.isExternal != true && $0.isExternalInsulin != true
        }.reduce(Decimal(0)) { sum, bolus in
            let units = bolus.deliveredUnits ?? bolus.amount ?? 0
            let length = bolusDeliveryRate > 0 ? NSDecimalNumber(decimal: units).doubleValue / bolusDeliveryRate : 0
            guard length > 0 else { return bolus.timestamp >= start && bolus.timestamp < end ? sum + units : sum }
            let overlap = min(bolus.timestamp.addingTimeInterval(length), end).timeIntervalSince(max(bolus.timestamp, start))
            return overlap > 0 ? sum + units * Decimal(overlap / length) : sum
        }

        let tempEvents = events.filter { $0.type == .tempBasal && $0.isScheduledBasal != true }
        // a temp runs to its own end or until the next one starts, whichever comes first. c381: its stored length is
        // in whole minutes, so a few seconds fall between one temp and the next; under a minute the earlier one still
        // covers them, as in TDD's scheduled-basal sweep (25 December, fourth tester: 0.31 U of scheduled basal in the
        // records after 23.5 h of watch mode, the pod had delivered none and TDD found 0.00 U)
        let temps = tempEvents.enumerated().map { index, event in
            let ownEnd = event.timestamp.addingTimeInterval(Double(event.duration ?? 0) * 60)
            let next = index + 1 < tempEvents.count ? tempEvents[index + 1].timestamp : ownEnd
            var end = min(ownEnd, next)
            if next > end, next.timeIntervalSince(end) < ScheduledBasalInference.minGapSeconds { end = next }
            return (start: event.timestamp, end: end, rate: event.amount ?? 0, reported: event.deliveredUnits)
        }
        let reportedTemps = temps.reduce(Decimal(0)) { sum, temp in
            guard let reported = temp.reported, temp.end > temp.start else { return sum }
            let overlap = min(temp.end, end).timeIntervalSince(max(temp.start, start))
            guard overlap > 0 else { return sum }
            return sum + reported * Decimal(overlap / temp.end.timeIntervalSince(temp.start))
        }
        let suspensions = events.filter { $0.type == .pumpSuspend || $0.type == .pumpResume }
        let profile = basalProfile.sorted { $0.minutes < $1.minutes }

        // c381: measured between the moments something changes, not a minute at a time: a minute's look that met a gap
        // of seconds counted the whole minute
        var boundaries = Set([start, end])
        for temp in temps {
            boundaries.insert(temp.start)
            boundaries.insert(temp.end)
        }
        suspensions.forEach { boundaries.insert($0.timestamp) }
        var day = calendar.startOfDay(for: start)
        while day < end {
            for entry in profile {
                if let boundary = calendar.date(bySettingHour: entry.minutes / 60, minute: entry.minutes % 60, second: 0, of: day) {
                    boundaries.insert(boundary)
                }
            }
            guard let nextDay = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            day = nextDay
        }
        let moments = boundaries.filter { $0 >= start && $0 <= end }.sorted()

        var unreportedTemps: Decimal = 0
        var scheduled: Decimal = 0
        for (time, next) in zip(moments, moments.dropFirst()) {
            let step = next.timeIntervalSince(time)
            if suspensions.last(where: { $0.timestamp <= time })?.type == .pumpSuspend {
                // nothing delivered
            } else if let temp = temps.last(where: { $0.start <= time }), time < temp.end {
                // a reported temp is counted by its total
                if temp.reported == nil { unreportedTemps += temp.rate * Decimal(step) / 3600 }
            } else {
                let minute = calendar.component(.hour, from: time) * 60 + calendar.component(.minute, from: time)
                let rate = profile.last(where: { $0.minutes <= minute })?.rate ?? profile.first?.rate ?? 0
                scheduled += rate * Decimal(step) / 3600
            }
        }
        let unreportedCount = temps.filter { $0.reported == nil && $0.end > start && $0.start < end }.count
        return ExpectedParts(
            boluses: boluses,
            reportedTemps: reportedTemps,
            unreportedTemps: unreportedTemps,
            scheduledBasal: scheduled,
            unreportedCount: unreportedCount
        )
    }
}

/// The pump's delivered total at a session's start and at its return. Kept until the watch's last records are in,
/// so the complete history judges the same span again.
extension UntetheredAudit {
    /// c368: whether the history holds a bolus still being delivered at `date`, at the pump's `bolusDeliveryRate`.
    static func bolusRunning(at date: Date, in history: [PumpHistoryEvent], bolusDeliveryRate: Double) -> Bool {
        guard bolusDeliveryRate > 0 else { return false }
        return history.contains { event in
            guard [.bolus, .smb].contains(event.type), event.isExternal != true, event.isExternalInsulin != true,
                  event.timestamp <= date
            else { return false }
            let units = NSDecimalNumber(decimal: event.amount ?? event.deliveredUnits ?? 0).doubleValue
            return event.timestamp.addingTimeInterval(units / bolusDeliveryRate) > date
        }
    }
}

struct UntetheredAuditPoint: Codable, Equatable {
    let epoch: Int
    let start: Date
    let startUnits: Double
    let end: Date
    let endUnits: Double
    /// The records already explain all the pod delivered in the span (c227): no insulin can be missing from them.
    var recordsCover: Bool?
    /// c368: the rest the pod had yet to give of a bolus it ran for no record, read at `end`; booked with the gap while
    /// no record holds a bolus running then. Nil for points that don't look (the pod gap check).
    var untrackedRest: Double?

    var delivered: Decimal { Decimal(endUnits - startUnits) }
}
