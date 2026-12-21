import CoreData
import Foundation

extension History {
    enum DeletionTarget: Identifiable {
        case glucose(GlucoseStored)
        case insulin(PumpEventStored)
        case carbs(CarbEntryStored)

        var id: NSManagedObjectID {
            switch self {
            case let .glucose(glucose): return glucose.objectID
            case let .insulin(pumpEvent): return pumpEvent.objectID
            case let .carbs(carbEntry): return carbEntry.objectID
            }
        }

        func title(units _: GlucoseUnits) -> String {
            switch self {
            case .glucose:
                return String(localized: "Delete Glucose?", comment: "Alert title for deleting glucose")
            case let .insulin(pumpEvent) where pumpEvent.isPodCountedInsulin:
                return String(localized: "Delete Pod-Counted Insulin?", comment: "Alert title for deleting the audit's entry")
            case .insulin:
                return String(localized: "Delete Insulin?", comment: "Alert title for deleting insulin")
            case let .carbs(carbEntry):
                if carbEntry.fpuID == nil {
                    return String(localized: "Delete Carbs?", comment: "Alert title for deleting carbs")
                }
                return carbEntry.isFPU
                    ? String(localized: "Delete Carbs Equivalents?", comment: "Alert title for deleting carb equivalents")
                    : String(localized: "Delete Carbs?", comment: "Alert title for deleting carbs")
            }
        }

        func message(units: GlucoseUnits) -> String? {
            switch self {
            case let .glucose(glucose):
                let glucoseToDisplay = Decimal(glucose.glucose).formatted(for: units)
                return (glucose.date ?? Date()).formatted(.timeOfDay)
                    + ", " + glucoseToDisplay + " " + units.rawValue
            case let .insulin(pumpEvent) where pumpEvent.isPodCountedInsulin:
                let amount = (pumpEvent.bolus?.amount?.decimalValue ?? 0).formatted(.insulin)
                return String(
                    localized: "The pod really delivered these \(amount) U, but the records that explain them haven't reached the iPhone yet. Deleting this entry removes \(amount) U from IOB, and Trio may then dose too much. It goes away by itself once the records are in.",
                    comment: "Alert message for deleting the audit's entry of pod-counted insulin"
                )
            case let .insulin(pumpEvent):
                var text = (pumpEvent.timestamp ?? Date()).formatted(.timeOfDay)
                    + ", "
                    + (pumpEvent.bolus?.amount?.decimalValue ?? 0).formatted(.insulin)
                    + String(localized: " U", comment: "Insulin unit")
                if let bolus = pumpEvent.bolus, bolus.isSMB {
                    text += String(localized: " SMB", comment: "Super Micro Bolus indicator in delete alert")
                }
                return text
            case let .carbs(carbEntry):
                if carbEntry.fpuID == nil {
                    return (carbEntry.date ?? Date()).formatted(.timeOfDay)
                        + ", "
                        + (Formatter.decimalFormatterWithTwoFractionDigits.string(for: carbEntry.carbs) ?? "0")
                        + String(localized: " g", comment: "gram of carbs")
                }
                return String(
                    localized: "All FPUs and the carbs of the meal will be deleted.",
                    comment: "Alert message for meal deletion"
                )
            }
        }
    }
}

extension PumpEventStored {
    /// c360, 20 December (third tester): the watch-mode audit's entry for insulin the pod's delivery counter shows
    /// and no record on the iPhone explains yet (`UntetheredPhoneManager.bookGap`, sync identifier "untethered-gap-…"
    /// in hex). Shown in the history as what it is, not as an SMB, and deleted only past a warning: it was taken for a
    /// "9.7 U SMB" and deleted, which left real insulin out of IOB until the watch's records came.
    var isPodCountedInsulin: Bool {
        syncIdentifier?.hasPrefix(Self.podCountedPrefix) == true
    }

    private static let podCountedPrefix = Data("untethered-gap-".utf8).map { String(format: "%02hhx", $0) }.joined()
}
