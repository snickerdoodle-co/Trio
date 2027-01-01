import Foundation

enum BolusShortcutLimit: String, JSON, CaseIterable, Identifiable {
    var id: String { rawValue }
    case notAllowed
    case limitWithSafetyChecks

    var displayName: String {
        switch self {
        case .notAllowed:
            return String(localized: "Not allowed")
        case .limitWithSafetyChecks:
            return String(localized: "Limit with Safety Checks")
        }
    }
}

struct TrioSettings: JSON, Equatable, Encodable {
    /// Maximum number of meal-time reminder preset buttons offered in the bolus calculator.
    static let mealTimeReminderPresetLimit = 3

    /// Drops non-positive and duplicate entries, sorts, and caps to `mealTimeReminderPresetLimit`.
    static func normalizedMealTimeReminderPresets(_ presets: [Decimal]) -> [Decimal] {
        let normalized = Array(Set(presets.filter { $0 > 0 })).sorted()
        return Array(normalized.prefix(mealTimeReminderPresetLimit))
    }

    var units: GlucoseUnits = .mgdL
    var dosingMode: DosingMode = .open
    var isUploadEnabled: Bool = false
    var isDownloadEnabled: Bool = false
    var useLocalGlucoseSource: Bool = false
    var localGlucosePort: Int = 8080
    var debugOptions: Bool = false
    var cgm: CGMType = .none
    var cgmPluginIdentifier: String = ""
    var uploadGlucose: Bool = true
    var uploadCGMSensorStates: Bool = false
    var useCalendar: Bool = false
    var displayCalendarIOBandCOB: Bool = false
    var displayCalendarEmojis: Bool = false
    var glucoseBadge: Bool = false
    var carbsRequiredThreshold: Decimal = 10
    var showCarbsRequiredBadge: Bool = true
    var useFPUconversion: Bool = false
    var individualAdjustmentFactor: Decimal = 0.5
    var minuteInterval: Decimal = 30
    var delay: Decimal = 60
    var useAppleHealth: Bool = false
    var smoothGlucose: Bool = false
    var eA1cDisplayUnit: EstimatedA1cDisplayUnit = .percent
    var high: Decimal = 180
    var low: Decimal = 70
    var glucoseColorScheme: GlucoseColorScheme = .dynamicColor
    var xGridLines: Bool = true
    var yGridLines: Bool = true
    var hideInsulinBadge: Bool = false
    var allowDilution: Bool = false
    var insulinConcentration: Decimal = 1
    var showCobIobChart: Bool = true
    var rulerMarks: Bool = true
    /// From 1 December to 6 January: snow behind the Home screen and the glucose bubble as a Christmas tree in the
    /// glucose's color.
    var christmasLook: Bool = true
    /// From 7 January to the end of February: snow behind the Home screen and a skier on the glucose curve; the glucose
    /// bubble stays as it is.
    var winterLook: Bool = true
    var bolusDisplayThreshold: BolusDisplayThreshold = .allUnits
    var forecastDisplayType: ForecastDisplayType = .cone
    var maxCarbs: Decimal = 250
    var maxFat: Decimal = 250
    var maxProtein: Decimal = 250
    var confirmBolusFaster: Bool = false
    var showForecastWatch: Bool = false
    /// Lets the watch start untethered mode from the phone's saved grant while the iPhone is unavailable. Off until
    /// chosen: the watch would dose from a copy of the phone's state that may be some time old.
    var allowUntetheredStartWithoutPhoneWatch: Bool = false
    /// With Allow Start Without iPhone on: the watch starts untethered mode by itself when the iPhone stops
    /// sending readings and is out of reach (Elias Maurer's fallback loop). Off until chosen.
    var fallbackLoopWatch: Bool = false
    /// The watch keeps Trio running through untethered mode with a workout session that is never saved.
    var untetheredWorkoutWatch: Bool = false
    /// What Extended Untethered Mode's minimal watch screen shows, and where.
    var watchGlanceLayout: WatchGlanceLayout = .standard
    /// Off: the workout keeps Trio running, but the wrist shows the full app, not the minimal screen.
    var watchGlanceEnabled: Bool = true
    /// Untethered watch mode offered at all: off, neither the phone nor the watch starts it.
    var untetheredModeWatch: Bool = true
    /// While untethered with the phone out of reach, the watch uploads its readings and loops to Nightscout itself,
    /// over Wi-Fi or its own cellular connection. Off until chosen.
    var nightscoutUploadWatch: Bool = false
    var watchUsageMode: WatchUsageMode = .companion
    /// The watch’s own urgent low alarm sounds through Silent Mode.
    var useCriticalAlertsWatch: Bool = false
    var uploadWatchReadingsToNightscout: Bool = false
    /// The watch's battery in the Nightscout device status; off, as followers may see Nightscout.
    var watchBatteryToNightscout: Bool = false
    var watchComplicationCornerValue: WatchComplicationValue = WatchComplicationDefaults.cornerValue
    var watchComplicationSecondaryValue: WatchComplicationValue = WatchComplicationDefaults.secondaryValue
    var watchComplicationStaleMinutes: Int = WatchComplicationDefaults.staleMinutes
    var watchComplicationColorMode: WatchComplicationColorMode = WatchComplicationDefaults.colorMode
    var overrideFactor: Decimal = 0.8
    var fattyMeals: Bool = false
    var fattyMealFactor: Decimal = 0.7
    var sweetMeals: Bool = false
    var sweetMealFactor: Decimal = 1
    var mealTimeReminderEnabled: Bool = false
    /// Face ID, Touch ID or the passcode before a bolus, a quick-pick bolus, logging external insulin or deleting insulin (Settings › Treatments ›
    /// Bolus Calculator). Off: no check.
    var requireBolusAuthentication: Bool = true
    var mealTimeReminderPresets: [Decimal] = [15, 30]
    var displayPresets: Bool = true
    var showMealTime: Bool = true
    var showMealNote: Bool = true
    var showExternalInsulin: Bool = true
    /// The treatment sheet's optional parts (Settings › Treatments › Treatment Sheet): carbs, the recommendation and the
    /// bolus are always there.
    var showTreatmentChart: Bool = true
    var treatmentSheetPills: [TreatmentSheetPill] = TreatmentSheetPill.defaultPills
    var treatmentSheetRows: [TreatmentSheetRow] = TreatmentSheetRow.defaultOrder
    var confirmBolus: Bool = false
    var enableQuickPickTreatments: Bool = false
    var useLiveActivity: Bool = false
    var lockScreenView: LockScreenView = .simple
    var smartStackView: LockScreenView = .simple
    var liveActivitySimpleFontSize: LiveActivityFontSize = .large
    var displayGlucoseForecasts: Bool = false
    var bolusShortcut: BolusShortcutLimit = .notAllowed
    var timeInRangeType: TimeInRangeType = .timeInTightRange
    var homeStatsPanelFace: HomeStatsPanelFace = .timeInRange
    var homeStatsPanelRange: HomeStatsPanelRange = .today
    var requireAdjustmentsConfirmation: Bool = false

    /// Whether the app should request iOS's Critical Alerts authorization, letting
    /// urgent alarms (e.g. urgent-low glucose, not-looping) bypass Silent Mode and Do Not Disturb.
    var useCriticalAlerts: Bool = false

    /// Selected Garmin watchface (Trio or SwissAlpine)
    var garminWatchface: GarminWatchface = .trio
    var garminDatafield: GarminDatafield = .none

    /// Primary attribute choice for Garmin display (COB, ISF, or Sensitivity Ratio)
    var primaryAttributeChoice: GarminPrimaryAttributeChoice = .cob

    /// Secondary attribute choice for Garmin display (TBR or Eventual BG)
    var secondaryAttributeChoice: GarminSecondaryAttributeChoice = .tbr

    /// Controls whether watchface data transmission is enabled
    var isWatchfaceDataEnabled: Bool = false

    /// Computed property that groups all Garmin settings into a single struct
    var garminSettings: GarminWatchSettings {
        get {
            GarminWatchSettings(
                watchface: garminWatchface,
                datafield: garminDatafield,
                primaryAttributeChoice: primaryAttributeChoice,
                secondaryAttributeChoice: secondaryAttributeChoice,
                isWatchfaceDataEnabled: isWatchfaceDataEnabled
            )
        }
        set {
            garminWatchface = newValue.watchface
            garminDatafield = newValue.datafield
            primaryAttributeChoice = newValue.primaryAttributeChoice
            secondaryAttributeChoice = newValue.secondaryAttributeChoice
            isWatchfaceDataEnabled = newValue.isWatchfaceDataEnabled
        }
    }
}

/// Used to decode settings keys that no longer have a matching stored property (e.g. renamed keys kept for migration).
private struct LegacyCodingKey: CodingKey {
    let stringValue: String
    init(stringValue: String) { self.stringValue = stringValue }
    var intValue: Int? { nil }
    init?(intValue _: Int) { nil }
}

/// The established pattern for migrating a renamed `TrioSettings` key: add the new property with its
/// default value, decode the new key first, and fall back to this for the old key's persisted value so
/// existing users keep their setting under the new name. Reuse this (rather than hand-rolling a legacy
/// container) for any future `TrioSettings` key rename.
private func decodeLegacyBool(from decoder: Decoder, legacyKey: String) -> Bool? {
    guard let legacyContainer = try? decoder.container(keyedBy: LegacyCodingKey.self) else { return nil }
    return try? legacyContainer.decode(Bool.self, forKey: LegacyCodingKey(stringValue: legacyKey))
}

extension TrioSettings: Decodable {
    /// Custom decoder to handle incomplete JSON and provide default values for missing fields
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        var settings = TrioSettings()

        if let units = try? container.decode(GlucoseUnits.self, forKey: .units) {
            settings.units = units
        }

        if let dosingMode = try? container.decode(DosingMode.self, forKey: .dosingMode) {
            settings.dosingMode = dosingMode
        } else if let legacyClosedLoop = decodeLegacyBool(from: decoder, legacyKey: "closedLoop") {
            // Migrate the pre-enum "closedLoop" key so existing users keep looping as before.
            settings.dosingMode = legacyClosedLoop ? .closed : .open
        }

        if let isUploadEnabled = try? container.decode(Bool.self, forKey: .isUploadEnabled) {
            settings.isUploadEnabled = isUploadEnabled
        }

        if let isDownloadEnabled = try? container.decode(Bool.self, forKey: .isDownloadEnabled) {
            settings.isDownloadEnabled = isDownloadEnabled
        }

        if let useLocalGlucoseSource = try? container.decode(Bool.self, forKey: .useLocalGlucoseSource) {
            settings.useLocalGlucoseSource = useLocalGlucoseSource
        }

        if let localGlucosePort = try? container.decode(Int.self, forKey: .localGlucosePort) {
            settings.localGlucosePort = localGlucosePort
        }

        if let debugOptions = try? container.decode(Bool.self, forKey: .debugOptions) {
            settings.debugOptions = debugOptions
        }

        if let cgm = try? container.decode(CGMType.self, forKey: .cgm) {
            settings.cgm = cgm
        }

        if let cgmPluginIdentifier = try? container.decode(String.self, forKey: .cgmPluginIdentifier) {
            settings.cgmPluginIdentifier = DeviceCatalog.cgmIdentifier(forPersistedIdentifier: cgmPluginIdentifier)
        }

        if let uploadGlucose = try? container.decode(Bool.self, forKey: .uploadGlucose) {
            settings.uploadGlucose = uploadGlucose
        }

        if let uploadCGMSensorStates = try? container.decode(Bool.self, forKey: .uploadCGMSensorStates) {
            settings.uploadCGMSensorStates = uploadCGMSensorStates
        }

        if let useCalendar = try? container.decode(Bool.self, forKey: .useCalendar) {
            settings.useCalendar = useCalendar
        }

        if let displayCalendarIOBandCOB = try? container.decode(Bool.self, forKey: .displayCalendarIOBandCOB) {
            settings.displayCalendarIOBandCOB = displayCalendarIOBandCOB
        }

        if let displayCalendarEmojis = try? container.decode(Bool.self, forKey: .displayCalendarEmojis) {
            settings.displayCalendarEmojis = displayCalendarEmojis
        }

        if let useAppleHealth = try? container.decode(Bool.self, forKey: .useAppleHealth) {
            settings.useAppleHealth = useAppleHealth
        }

        if let glucoseBadge = try? container.decode(Bool.self, forKey: .glucoseBadge) {
            settings.glucoseBadge = glucoseBadge
        }

        if let useFPUconversion = try? container.decode(Bool.self, forKey: .useFPUconversion) {
            settings.useFPUconversion = useFPUconversion
        }

        if let individualAdjustmentFactor = try? container.decode(Decimal.self, forKey: .individualAdjustmentFactor) {
            settings.individualAdjustmentFactor = individualAdjustmentFactor
        }

        if let fattyMeals = try? container.decode(Bool.self, forKey: .fattyMeals) {
            settings.fattyMeals = fattyMeals
        }

        if let fattyMealFactor = try? container.decode(Decimal.self, forKey: .fattyMealFactor) {
            settings.fattyMealFactor = fattyMealFactor
        }

        if let sweetMeals = try? container.decode(Bool.self, forKey: .sweetMeals) {
            settings.sweetMeals = sweetMeals
        }

        if let sweetMealFactor = try? container.decode(Decimal.self, forKey: .sweetMealFactor) {
            settings.sweetMealFactor = sweetMealFactor
        }

        if let mealTimeReminderEnabled = try? container.decode(Bool.self, forKey: .mealTimeReminderEnabled) {
            settings.mealTimeReminderEnabled = mealTimeReminderEnabled
        }

        if let requireBolusAuthentication = try? container.decode(Bool.self, forKey: .requireBolusAuthentication) {
            settings.requireBolusAuthentication = requireBolusAuthentication
        }

        if let mealTimeReminderPresets = try? container.decode([Decimal].self, forKey: .mealTimeReminderPresets) {
            settings.mealTimeReminderPresets = TrioSettings.normalizedMealTimeReminderPresets(mealTimeReminderPresets)
        }

        if let overrideFactor = try? container.decode(Decimal.self, forKey: .overrideFactor) {
            settings.overrideFactor = overrideFactor
        }

        if let minuteInterval = try? container.decode(Decimal.self, forKey: .minuteInterval) {
            settings.minuteInterval = minuteInterval
        }

        if let delay = try? container.decode(Decimal.self, forKey: .delay) {
            settings.delay = delay
        }

        if let carbsRequiredThreshold = try? container.decode(Decimal.self, forKey: .carbsRequiredThreshold) {
            settings.carbsRequiredThreshold = carbsRequiredThreshold
        }

        if let showCarbsRequiredBadge = try? container.decode(Bool.self, forKey: .showCarbsRequiredBadge) {
            settings.showCarbsRequiredBadge = showCarbsRequiredBadge
        }

        if let smoothGlucose = try? container.decode(Bool.self, forKey: .smoothGlucose) {
            settings.smoothGlucose = smoothGlucose
        }

        if let low = try? container.decode(Decimal.self, forKey: .low) {
            settings.low = low
        }

        if let high = try? container.decode(Decimal.self, forKey: .high) {
            settings.high = high
        }

        if let glucoseColorScheme = try? container.decode(GlucoseColorScheme.self, forKey: .glucoseColorScheme) {
            settings.glucoseColorScheme = glucoseColorScheme
        }

        if let xGridLines = try? container.decode(Bool.self, forKey: .xGridLines) {
            settings.xGridLines = xGridLines
        }

        if let yGridLines = try? container.decode(Bool.self, forKey: .yGridLines) {
            settings.yGridLines = yGridLines
        }

        if let showCobIobChart = try? container.decode(Bool.self, forKey: .showCobIobChart) {
            settings.showCobIobChart = showCobIobChart
        }

        if let hideInsulinBadge = try? container.decode(Bool.self, forKey: .hideInsulinBadge) {
            settings.hideInsulinBadge = hideInsulinBadge
        }

        if let allowDilution = try? container.decode(Bool.self, forKey: .allowDilution) {
            settings.allowDilution = allowDilution
        }

        if let insulinConcentration = try? container.decode(Decimal.self, forKey: .insulinConcentration) {
            settings.insulinConcentration = insulinConcentration
        }

        if let rulerMarks = try? container.decode(Bool.self, forKey: .rulerMarks) {
            settings.rulerMarks = rulerMarks
        }

        if let useCriticalAlerts = try? container.decode(Bool.self, forKey: .useCriticalAlerts) {
            settings.useCriticalAlerts = useCriticalAlerts
        }

        if let christmasLook = try? container.decode(Bool.self, forKey: .christmasLook) {
            settings.christmasLook = christmasLook
        }

        if let winterLook = try? container.decode(Bool.self, forKey: .winterLook) {
            settings.winterLook = winterLook
        }

        if let bolusDisplayThreshold = try? container.decode(BolusDisplayThreshold.self, forKey: .bolusDisplayThreshold) {
            settings.bolusDisplayThreshold = bolusDisplayThreshold
        }

        if let forecastDisplayType = try? container.decode(ForecastDisplayType.self, forKey: .forecastDisplayType) {
            settings.forecastDisplayType = forecastDisplayType
        }

        if let eA1cDisplayUnit = try? container.decode(EstimatedA1cDisplayUnit.self, forKey: .eA1cDisplayUnit) {
            settings.eA1cDisplayUnit = eA1cDisplayUnit
        }

        if let maxCarbs = try? container.decode(Decimal.self, forKey: .maxCarbs) {
            settings.maxCarbs = maxCarbs
        }

        if let maxFat = try? container.decode(Decimal.self, forKey: .maxFat) {
            settings.maxFat = maxFat
        }

        if let maxProtein = try? container.decode(Decimal.self, forKey: .maxProtein) {
            settings.maxProtein = maxProtein
        }

        if let confirmBolusFaster = try? container.decode(Bool.self, forKey: .confirmBolusFaster) {
            settings.confirmBolusFaster = confirmBolusFaster
        }

        if let allowStart = try? container.decode(Bool.self, forKey: .allowUntetheredStartWithoutPhoneWatch) {
            settings.allowUntetheredStartWithoutPhoneWatch = allowStart
        }

        if let fallbackLoopWatch = try? container.decode(Bool.self, forKey: .fallbackLoopWatch) {
            settings.fallbackLoopWatch = fallbackLoopWatch
        }

        if let untetheredWorkoutWatch = try? container.decode(Bool.self, forKey: .untetheredWorkoutWatch) {
            settings.untetheredWorkoutWatch = untetheredWorkoutWatch
        }

        if let watchGlanceLayout = try? container.decode(WatchGlanceLayout.self, forKey: .watchGlanceLayout) {
            settings.watchGlanceLayout = watchGlanceLayout
        }

        if let watchGlanceEnabled = try? container.decode(Bool.self, forKey: .watchGlanceEnabled) {
            settings.watchGlanceEnabled = watchGlanceEnabled
        }

        if let showForecastWatch = try? container.decode(Bool.self, forKey: .showForecastWatch) {
            settings.showForecastWatch = showForecastWatch
        }

        if let untetheredModeWatch = try? container.decode(Bool.self, forKey: .untetheredModeWatch) {
            settings.untetheredModeWatch = untetheredModeWatch
        }

        if let nightscoutUploadWatch = try? container.decode(Bool.self, forKey: .nightscoutUploadWatch) {
            settings.nightscoutUploadWatch = nightscoutUploadWatch
        }

        if let watchUsageMode = try? container.decode(WatchUsageMode.self, forKey: .watchUsageMode) {
            settings.watchUsageMode = watchUsageMode
        }

        if let useCriticalAlertsWatch = try? container.decode(Bool.self, forKey: .useCriticalAlertsWatch) {
            settings.useCriticalAlertsWatch = useCriticalAlertsWatch
        }

        if let value = try? container.decode(Bool.self, forKey: .uploadWatchReadingsToNightscout) {
            settings.uploadWatchReadingsToNightscout = value
        }

        if let watchBatteryToNightscout = try? container.decode(Bool.self, forKey: .watchBatteryToNightscout) {
            settings.watchBatteryToNightscout = watchBatteryToNightscout
        }

        if let value = try? container.decode(WatchComplicationValue.self, forKey: .watchComplicationCornerValue) {
            settings.watchComplicationCornerValue = value
        }

        if let value = try? container.decode(WatchComplicationValue.self, forKey: .watchComplicationSecondaryValue) {
            settings.watchComplicationSecondaryValue = value
        }

        if let value = try? container.decode(Int.self, forKey: .watchComplicationStaleMinutes) {
            settings.watchComplicationStaleMinutes = WatchComplicationDefaults.clampedStaleMinutes(value)
        }

        if let value = try? container.decode(WatchComplicationColorMode.self, forKey: .watchComplicationColorMode) {
            settings.watchComplicationColorMode = value
        }

        if let displayPresets = try? container.decode(Bool.self, forKey: .displayPresets) {
            settings.displayPresets = displayPresets
        }

        if let showMealTime = try? container.decode(Bool.self, forKey: .showMealTime) {
            settings.showMealTime = showMealTime
        }

        if let showMealNote = try? container.decode(Bool.self, forKey: .showMealNote) {
            settings.showMealNote = showMealNote
        }

        if let showExternalInsulin = try? container.decode(Bool.self, forKey: .showExternalInsulin) {
            settings.showExternalInsulin = showExternalInsulin
        }

        if let value = try? container.decode(Bool.self, forKey: .showTreatmentChart) {
            settings.showTreatmentChart = value
        }

        // read as names, so a part a later build drops (or adds) doesn't lose the whole layout
        if let raw = try? container.decode([String].self, forKey: .treatmentSheetPills) {
            settings.treatmentSheetPills = TreatmentSheetPill.normalized(raw.compactMap(TreatmentSheetPill.init(rawValue:)))
        }

        if let raw = try? container.decode([String].self, forKey: .treatmentSheetRows) {
            settings.treatmentSheetRows = TreatmentSheetRow.normalized(raw.compactMap(TreatmentSheetRow.init(rawValue:)))
        }

        if let confirmBolus = try? container.decode(Bool.self, forKey: .confirmBolus) {
            settings.confirmBolus = confirmBolus
        }

        if let enableQuickPickTreatments = try? container.decode(Bool.self, forKey: .enableQuickPickTreatments) {
            settings.enableQuickPickTreatments = enableQuickPickTreatments
        } else if let legacyValue = decodeLegacyBool(from: decoder, legacyKey: "enableQuickBolus") {
            // Migrate the pre-rename "enableQuickBolus" key so existing users keep their opt-in.
            settings.enableQuickPickTreatments = legacyValue
        }

        if let useLiveActivity = try? container.decode(Bool.self, forKey: .useLiveActivity) {
            settings.useLiveActivity = useLiveActivity
        }

        if let lockScreenView = try? container.decode(LockScreenView.self, forKey: .lockScreenView) {
            settings.lockScreenView = lockScreenView
        }

        if let smartStackView = try? container.decode(LockScreenView.self, forKey: .smartStackView) {
            settings.smartStackView = smartStackView
        }

        if let liveActivitySimpleFontSize = try? container
            .decode(LiveActivityFontSize.self, forKey: .liveActivitySimpleFontSize)
        {
            settings.liveActivitySimpleFontSize = liveActivitySimpleFontSize
        }

        if let displayGlucoseForecasts = try? container.decode(Bool.self, forKey: .displayGlucoseForecasts) {
            settings.displayGlucoseForecasts = displayGlucoseForecasts
        }

        if let bolusShortcut = try? container.decode(BolusShortcutLimit.self, forKey: .bolusShortcut) {
            settings.bolusShortcut = bolusShortcut
        }

        if let timeInRangeType = try? container.decode(TimeInRangeType.self, forKey: .timeInRangeType) {
            settings.timeInRangeType = timeInRangeType
        }

        if let homeStatsPanelFace = try? container.decode(HomeStatsPanelFace.self, forKey: .homeStatsPanelFace) {
            settings.homeStatsPanelFace = homeStatsPanelFace
        }

        if let homeStatsPanelRange = try? container.decode(HomeStatsPanelRange.self, forKey: .homeStatsPanelRange) {
            settings.homeStatsPanelRange = homeStatsPanelRange
        }

        if let requireAdjustmentsConfirmation = try? container.decode(Bool.self, forKey: .requireAdjustmentsConfirmation) {
            settings.requireAdjustmentsConfirmation = requireAdjustmentsConfirmation
        }

        if let garminWatchface = try? container.decode(GarminWatchface.self, forKey: .garminWatchface) {
            settings.garminWatchface = garminWatchface
        }

        if let garminDatafield = try? container.decode(GarminDatafield.self, forKey: .garminDatafield) {
            settings.garminDatafield = garminDatafield
        }

        if let primaryAttributeChoice = try? container
            .decode(GarminPrimaryAttributeChoice.self, forKey: .primaryAttributeChoice)
        {
            settings.primaryAttributeChoice = primaryAttributeChoice
        }

        if let secondaryAttributeChoice = try? container.decode(
            GarminSecondaryAttributeChoice.self,
            forKey: .secondaryAttributeChoice
        ) {
            settings.secondaryAttributeChoice = secondaryAttributeChoice
        }

        if let isWatchfaceDataEnabled = try? container.decode(Bool.self, forKey: .isWatchfaceDataEnabled) {
            settings.isWatchfaceDataEnabled = isWatchfaceDataEnabled
        }

        // before the sheet could be arranged, meal time, note and external insulin each had a switch: what was
        // switched off stays off
        if !container.contains(.treatmentSheetRows) {
            settings.treatmentSheetRows = TreatmentSheetRow.defaultOrder.filter { row in
                switch row {
                case .mealTime: settings.showMealTime
                case .note: settings.showMealNote
                case .externalInsulin: settings.showExternalInsulin
                default: true
                }
            }
        }

        self = settings
    }
}


/// A row of the treatment sheet, in the order the user chose (Settings › Treatments › Treatment Sheet).
enum TreatmentSheetRow: String, Codable, CaseIterable, Identifiable {
    case carbs
    case fatProtein
    case mealTime
    case note
    case bolusOptions
    case iob
    case recommendation
    case bolus
    case mealReminder
    case externalInsulin

    var id: String { rawValue }

    /// Always on the sheet: what a treatment needs.
    var isRequired: Bool { self == .carbs || self == .recommendation || self == .bolus }

    /// The sheet as it was before it could be arranged (dev's: no IOB row, IOB is a pill).
    static let defaultOrder: [TreatmentSheetRow] = [
        .carbs, .fatProtein, .mealTime, .note, .bolusOptions, .recommendation, .bolus, .mealReminder, .externalInsulin
    ]

    /// Each row once, and the required ones always there (at their usual place when missing).
    static func normalized(_ rows: [TreatmentSheetRow]) -> [TreatmentSheetRow] {
        var result: [TreatmentSheetRow] = []
        for row in rows where !result.contains(row) {
            result.append(row)
        }
        for required in defaultOrder where required.isRequired && !result.contains(required) {
            // after the row that precedes it by default, if that is there
            let before = defaultOrder.prefix { $0 != required }.last { result.contains($0) }
            let index = before.flatMap { result.firstIndex(of: $0) }.map { $0 + 1 } ?? 0
            result.insert(required, at: index)
        }
        return result
    }
}

/// A pill above the treatment sheet's chart.
enum TreatmentSheetPill: String, Codable, CaseIterable, Identifiable {
    case carbs
    case currentGlucose
    case eventualGlucose
    case iob
    case cob

    var id: String { rawValue }

    static let limit = 4
    /// dev's pills: IOB, COB and eventual glucose.
    static let defaultPills: [TreatmentSheetPill] = [.iob, .cob, .eventualGlucose]

    static func normalized(_ pills: [TreatmentSheetPill]) -> [TreatmentSheetPill] {
        var result: [TreatmentSheetPill] = []
        for pill in pills where !result.contains(pill) && result.count < limit {
            result.append(pill)
        }
        return result
    }
}
