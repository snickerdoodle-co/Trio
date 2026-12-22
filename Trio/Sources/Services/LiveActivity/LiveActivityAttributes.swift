import ActivityKit
import Foundation

struct LiveActivityAttributes: ActivityAttributes {
    enum LiveActivityItem: String, Hashable, Codable, Equatable {
        case currentGlucoseLarge
        case currentGlucoseLargeUncolored
        case currentGlucose
        case currentGlucoseColored
        case currentGlucoseWide
        case currentGlucoseWideUncolored
        case iob
        case cob
        case updatedLabel
        case totalDailyDose
        case empty
        case wideContinuation

        static let defaultItems: [Self] = [.currentGlucoseLarge, .iob, .cob, .updatedLabel]
    }

    struct SimpleViewStyle: Codable, Hashable {
        let fontSize: LiveActivityFontSize

        static let `default` = SimpleViewStyle(fontSize: .large)
    }

    struct ContentState: Codable, Hashable {
        let unit: String
        let bg: String
        /// Latest glucose reading in mg/dL; nil when no reading is shown.
        let glucose: Decimal?
        let direction: String?
        let change: String
        let date: Date?
        let highGlucose: Decimal
        let lowGlucose: Decimal
        let target: Decimal
        let glucoseColorScheme: String
        let useDetailedViewIOS: Bool
        let useDetailedViewWatchOS: Bool
        let simpleViewStyle: SimpleViewStyle
        let detailedViewState: ContentAdditionalState

        /// true for the first state that is set on the activity
        let isInitialState: Bool
        /// The watch has the pump (watch mode): the iPhone's loop data is the watch's to give, so the activity shows
        /// "Watch mode" instead of its last loop, and goes stale by the readings only. Optional: older states decode.
        var watchMode: Bool? = nil

        /// Watch mode without a loop of the watch's in the last 30 minutes on the phone: IOB and COB show "--".
        var hidesLoopValues: Bool { watchMode == true && date == nil }

        /// c363, 21 December (third tester): the sensor's newest reading marked unreliable, in the user's unit, when
        /// it's newer than the last reliable one and "Show Unreliable Sensor Readings" is on. Shown in the reading's
        /// place, greyed with a ⚠︎ and no trend arrow, as on Home; never used for dosing.
        var unsureBG: String? = nil
        /// What the Live Activity shows as the reading.
        var shownBG: String { unsureBG.map { "⚠︎\u{2009}\($0)" } ?? bg }
        var isUnsure: Bool { unsureBG != nil }
    }

    struct ContentAdditionalState: Codable, Hashable {
        let chart: [ChartItem]
        let rotationDegrees: Double
        let cob: Decimal
        let iob: Decimal
        let tdd: Decimal
        let isOverrideActive: Bool
        let overrideName: String
        let overrideDate: Date
        let overrideDuration: Decimal
        let overrideTarget: Decimal
        let isTempTargetActive: Bool
        let tempTargetName: String
        let tempTargetDate: Date
        let tempTargetDuration: Decimal
        let tempTargetTarget: Decimal
        let widgetItems: [LiveActivityItem]
        let minForecast: [Int]
        let maxForecast: [Int]
        let forecastLines: [ForecastLine]
        let forecastDisplayType: String
    }

    struct ChartItem: Codable, Hashable {
        let value: Decimal
        let date: Date
    }

    struct ForecastLine: Codable, Hashable {
        let type: String
        let values: [Int]
    }

    let startDate: Date
}
