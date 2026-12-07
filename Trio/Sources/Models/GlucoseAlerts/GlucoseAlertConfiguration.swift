import Foundation

struct GlucoseAlertConfiguration: Codable, Equatable {
    var dayStart: TimeOfDay
    var nightStart: TimeOfDay
    /// Force Trio alarms on even when the CGM advertises its own.
    var forceTrioAlertsWhenCGMProvidesOwn: Bool
    /// The watch's strong high alarm: firm taps every 15 minutes while high and not falling, until Got it (an hour's
    /// pause), and in watch mode "Did You Bolus?" after a steep rise without a bolus. Only between its own hours, as it
    /// disturbs when one already knows (7 December, for a tester whose child didn't notice a high).
    var strongHighOnWatch: Bool
    var strongHighFrom: TimeOfDay
    var strongHighUntil: TimeOfDay

    init(
        dayStart: TimeOfDay = TimeOfDay(hour: 6, minute: 0),
        nightStart: TimeOfDay = TimeOfDay(hour: 22, minute: 0),
        forceTrioAlertsWhenCGMProvidesOwn: Bool = false,
        strongHighOnWatch: Bool = false,
        strongHighFrom: TimeOfDay = TimeOfDay(hour: 7, minute: 0),
        strongHighUntil: TimeOfDay = TimeOfDay(hour: 21, minute: 0)
    ) {
        self.dayStart = dayStart
        self.nightStart = nightStart
        self.forceTrioAlertsWhenCGMProvidesOwn = forceTrioAlertsWhenCGMProvidesOwn
        self.strongHighOnWatch = strongHighOnWatch
        self.strongHighFrom = strongHighFrom
        self.strongHighUntil = strongHighUntil
    }

    private enum CodingKeys: String, CodingKey {
        case dayStart
        case nightStart
        case forceTrioAlertsWhenCGMProvidesOwn
        case strongHighOnWatch
        case strongHighFrom
        case strongHighUntil
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        dayStart = try container.decode(TimeOfDay.self, forKey: .dayStart)
        nightStart = try container.decode(TimeOfDay.self, forKey: .nightStart)
        forceTrioAlertsWhenCGMProvidesOwn = try container.decodeIfPresent(
            Bool.self,
            forKey: .forceTrioAlertsWhenCGMProvidesOwn
        ) ?? false
        let defaults = GlucoseAlertConfiguration()
        strongHighOnWatch = try container.decodeIfPresent(Bool.self, forKey: .strongHighOnWatch) ?? false
        strongHighFrom = try container.decodeIfPresent(TimeOfDay.self, forKey: .strongHighFrom) ?? defaults.strongHighFrom
        strongHighUntil = try container.decodeIfPresent(TimeOfDay.self, forKey: .strongHighUntil) ?? defaults.strongHighUntil
    }

    /// Resolve whether `date` falls into the user's "night" window. Mirrors
    /// LoopFollow's logic: handles both same-day (06→22) and wrap-around
    /// (22→06) ranges. When `nightStart >= dayStart`, night is "later than
    /// nightStart OR earlier than dayStart"; otherwise night is the slice
    /// between nightStart and dayStart.
    func isNight(at date: Date, calendar: Calendar = .current) -> Bool {
        let startOfDay = calendar.startOfDay(for: date)
        guard
            let dayStartDate = calendar.date(
                bySettingHour: dayStart.hour,
                minute: dayStart.minute,
                second: 0,
                of: startOfDay
            ),
            let nightStartDate = calendar.date(
                bySettingHour: nightStart.hour,
                minute: nightStart.minute,
                second: 0,
                of: startOfDay
            )
        else { return false }

        if nightStartDate >= dayStartDate {
            return date >= nightStartDate || date < dayStartDate
        } else {
            return date >= nightStartDate && date < dayStartDate
        }
    }
}
