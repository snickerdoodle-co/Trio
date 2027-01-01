import SwiftUI

extension BolusCalculatorConfig {
    final class StateModel: BaseStateModel<Provider> {
        @Injected() var mealTimeReminderService: MealTimeReminderService!

        @Published var units: GlucoseUnits = .mgdL
        @Published var overrideFactor: Decimal = 0
        @Published var fattyMeals: Bool = false
        @Published var fattyMealFactor: Decimal = 0
        @Published var sweetMeals: Bool = false
        @Published var sweetMealFactor: Decimal = 0
        @Published var mealTimeReminderEnabled: Bool = false
        @Published var requireBolusAuthentication: Bool = true
        @Published var mealTimeReminderPresets: [Decimal] = [15, 30]
        @Published var displayPresets: Bool = true
        @Published var showMealTime: Bool = true
        @Published var showMealNote: Bool = true
        @Published var showExternalInsulin: Bool = true
        @Published var confirmBolusWhenVeryLowGlucose: Bool = false
        @Published var showTreatmentChart: Bool = true
        @Published var treatmentSheetRows: [TreatmentSheetRow] = TreatmentSheetRow.defaultOrder
        @Published var treatmentSheetPills: [TreatmentSheetPill] = TreatmentSheetPill.defaultPills
        /// Read only here: whether fat and protein can be entered at all (Meal Settings).
        @Published var useFPUconversion: Bool = false

        override func subscribe() {
            units = settingsManager.settings.units

            subscribeSetting(\.overrideFactor, on: $overrideFactor) { overrideFactor = $0 }
            subscribeSetting(\.fattyMeals, on: $fattyMeals) { fattyMeals = $0 }
            subscribeSetting(\.displayPresets, on: $displayPresets) { displayPresets = $0 }
            subscribeSetting(\.showMealTime, on: $showMealTime) { showMealTime = $0 }
            subscribeSetting(\.showMealNote, on: $showMealNote) { showMealNote = $0 }
            subscribeSetting(\.showExternalInsulin, on: $showExternalInsulin) { showExternalInsulin = $0 }
            subscribeSetting(\.fattyMealFactor, on: $fattyMealFactor) { fattyMealFactor = $0 }
            subscribeSetting(\.sweetMeals, on: $sweetMeals) { sweetMeals = $0 }
            subscribeSetting(\.sweetMealFactor, on: $sweetMealFactor) { sweetMealFactor = $0 }
            subscribeSetting(\.confirmBolus, on: $confirmBolusWhenVeryLowGlucose) { confirmBolusWhenVeryLowGlucose = $0 }
            subscribeSetting(\.mealTimeReminderEnabled, on: $mealTimeReminderEnabled) { mealTimeReminderEnabled = $0
            } didSet: { [weak self] enabled in
                guard enabled, let self else { return }
                Task { await self.mealTimeReminderService.requestAuthorization() }
            }
            subscribeSetting(\.mealTimeReminderPresets, on: $mealTimeReminderPresets) { mealTimeReminderPresets = $0 }
            subscribeSetting(\.requireBolusAuthentication, on: $requireBolusAuthentication) { requireBolusAuthentication = $0 }
            subscribeSetting(\.showTreatmentChart, on: $showTreatmentChart) { showTreatmentChart = $0 }
            subscribeSetting(\.treatmentSheetRows, on: $treatmentSheetRows) { treatmentSheetRows = $0 }
            subscribeSetting(\.treatmentSheetPills, on: $treatmentSheetPills) { treatmentSheetPills = $0 }
            useFPUconversion = settingsManager.settings.useFPUconversion
        }
    }
}

extension BolusCalculatorConfig.StateModel: SettingsObserver {
    func settingsDidChange(_: TrioSettings) {
        units = settingsManager.settings.units
        useFPUconversion = settingsManager.settings.useFPUconversion
    }
}
