import CoreData
import Foundation
import Swinject

class TrioRemoteControl: Injectable {
    // Container-scoped singleton; shared is a convenience accessor for APNS/App Intents entry points
    static var shared: TrioRemoteControl { TrioApp.resolver.resolve(TrioRemoteControl.self)! }

    @Injected() internal var tempTargetsStorage: TempTargetsStorage!
    @Injected() internal var carbsStorage: CarbsStorage!
    @Injected() internal var nightscoutManager: NightscoutManager!
    @Injected() internal var adjustmentManager: AdjustmentManager!
    @Injected() internal var settings: SettingsManager!
    @Injected() internal var bolusSafetyValidator: BolusSafetyValidator!
    @Injected() internal var carbEntryMutationService: CarbEntryMutationService!
    @Injected() internal var apsManager: APSManager!
    @Injected() internal var therapyProfileManager: TherapyProfileManager!

    /// How long before now a command may have been sent.
    static let timeWindow: TimeInterval = 720
    /// How far ahead of now a command's send time may lie, for clock differences between the devices.
    static let futureTolerance: TimeInterval = 120

    private let commandQueue = RemoteCommandQueue()
    /// Core Data context the treatment guard reads boluses and carb entries from.
    var treatmentGuardStoreContext: () -> NSManagedObjectContext = { CoreDataStack.shared.newTaskContext() }
    /// Accessed only from `commandQueue`.
    @Persisted(key: "TrioRemoteControl.handledRemoteCommands") private var handledCommands = HandledRemoteCommands()

    private let pendingRemoteBolusLock = NSLock()
    private var pendingRemoteBolusValue: RemoteTreatmentGuard.InFlightBolus?
    /// The last remote bolus handed to the pump; counted by the treatment guard until it is in the dose history.
    var pendingRemoteBolus: RemoteTreatmentGuard.InFlightBolus? {
        get {
            pendingRemoteBolusLock.lock()
            defer { pendingRemoteBolusLock.unlock() }
            return pendingRemoteBolusValue
        }
        set {
            pendingRemoteBolusLock.lock()
            defer { pendingRemoteBolusLock.unlock() }
            pendingRemoteBolusValue = newValue
        }
    }

    /// Command ids of profile commands, kept for twice the accepted clock skew.
    let seenProfileCommands = RemoteCommandReplayGuard(window: 1200)

    init(resolver: Resolver) {
        injectServices(resolver)
    }

    /// Clears the pending remote bolus if it is still `pending`.
    func clearPendingRemoteBolus(_ pending: RemoteTreatmentGuard.InFlightBolus) {
        pendingRemoteBolusLock.lock()
        defer { pendingRemoteBolusLock.unlock() }
        if pendingRemoteBolusValue == pending {
            pendingRemoteBolusValue = nil
        }
    }

    /// Records `payload` as handled and returns true, or returns false when the same command was already handled.
    /// A repeated command is logged to the app log only; the sender gets no reply and Nightscout no note.
    func markFirstHandling(of payload: CommandPayload, at date: Date) -> Bool {
        var handled = handledCommands
        let isFirst = handled.markHandled(payload, at: date)
        handledCommands = handled
        if !isFirst {
            warning(.remote, "Command already handled. Details: \(payload.humanReadableDescription())")
        }
        return isFirst
    }

    /// Rejection message for a command sent `timeDifference` seconds ago, or nil when it is within the window.
    /// The watch holds the pump and LoopFollow's command also went straight to it, which answers the sender itself.
    static func watchGetsOwnCopy(of type: CommandType) -> Bool {
        !UntetheredGate.state.session.isIdle && type.reachesWatchInWatchMode
            && !(UserDefaults.standard.string(forKey: BaseWatchManager.watchPushTokenKey) ?? "").isEmpty
    }

    /// c380: the wait for the watch's answer ran out. With its own copy the watch may well have done it and answered the
    /// sender already (25 December, fourth tester: the override started on the watch from its own push 1 s after
    /// sending and its answer went out, and 75 s later this iPhone, out of the watch's reach, said "No answer").
    static func noWatchAnswerMessage(watchHadOwnCopy: Bool) -> String {
        watchHadOwnCopy
            ? "The Apple Watch didn't answer this iPhone in time. It may also have got the command directly and answered you itself: if its answer came, it's done. Otherwise it may still carry this out within 10 minutes of sending: check before sending again."
            : "No answer from the Apple Watch yet. It may still carry this out within 10 minutes of sending: check before sending again."
    }

    /// `watchHadOwnCopy`: the watch holds the pump and gets LoopFollow's commands straight (c378, 24 December: a 1 U
    /// bolus the watch gave from its own copy at once, and this phone's copy, 15 minutes late, answered only
    /// "rejected", as if nothing had been given).
    static func timestampRejection(timeDifference: TimeInterval, watchHadOwnCopy: Bool = false) -> String? {
        if timeDifference > timeWindow {
            if watchHadOwnCopy {
                let minutes = max(1, Int((timeDifference / 60).rounded()))
                return "This iPhone got the command \(minutes) min late, and didn't carry it out. The Apple Watch may have had its own copy: check LoopFollow's treatments before sending it again."
            }
            return "Command rejected: the message is too old (sent \(Int(timeDifference)) seconds ago)."
        }
        if timeDifference < -futureTolerance {
            return "Command rejected: the message has an invalid future timestamp."
        }
        return nil
    }

    /// Handles one remote command at a time, in arrival order.
    func handleRemoteNotification(encryptedData: String) async throws {
        try await commandQueue.run {
            try await self.processRemoteNotification(encryptedData: encryptedData)
        }
    }

    private func processRemoteNotification(encryptedData: String) async throws {
        let isTrioRemoteControlEnabled = UserDefaults.standard.bool(forKey: "isTrioRemoteControlEnabled")
        guard isTrioRemoteControlEnabled else {
            await logError("Remote command received, but remote control is disabled in settings. Ignoring the command.")
            return
        }

        let storedSecret = UserDefaults.standard.string(forKey: "trioRemoteControlSharedSecret") ?? ""
        guard !storedSecret.isEmpty else {
            await logError("Command rejected: shared secret is missing in settings. Cannot authenticate the command.")
            return
        }

        let messenger = SecureMessenger(sharedSecret: storedSecret)

        let commandPayload: CommandPayload
        do throws (SecureMessengerError) {
            commandPayload = try messenger.decrypt(base64EncodedString: encryptedData)
        } catch {
            let note = switch error {
            case .invalidMessage:
                "Command rejected: the message is not a valid remote command."
            case .authenticationFailed:
                "Command rejected: shared secret does not match. Enter the same shared secret in LoopFollow and in Trio's Remote Control settings."
            case .undecodableCommand:
                "Command rejected: the shared secret is correct, but this version of Trio cannot read the command. Check that Trio and LoopFollow are up to date."
            }
            await logError(note, logMessage: "\(note) Error: \(error)")
            return
        }

        // A repeat of a handled command is logged only, also when it arrives after the time window
        if !commandPayload.commandType.hasOwnReplayGuard, handledCommands.handledCommandId(of: commandPayload, at: Date()) {
            warning(.remote, "Command already handled. Details: \(commandPayload.humanReadableDescription())")
            return
        }

        let currentTime = Date().timeIntervalSince1970
        let timeDifference = currentTime - commandPayload.timestamp

        let watchHadOwnCopy = Self.watchGetsOwnCopy(of: commandPayload.commandType)
        if let rejection = Self.timestampRejection(timeDifference: timeDifference, watchHadOwnCopy: watchHadOwnCopy) {
            await logError(
                rejection,
                payload: commandPayload,
                ack: RemoteCommandAck(commandId: commandPayload.commandId, mealId: commandPayload.mealId, result: .rejected)
            )
            return
        }

        debug(.remote, "Command authenticated, sent \(Int(timeDifference)) s ago")

        guard commandPayload.commandType.hasOwnReplayGuard || markFirstHandling(of: commandPayload, at: Date()) else { return }
        guard UntetheredGate.state.session.isIdle else {
            switch commandPayload.commandType {
            case .bolus,
                 .meal:
                await forwardToWatch(commandPayload)
            case .startOverride,
                 .cancelOverride,
                 .tempTarget,
                 .cancelTempTarget:
                await forwardAdjustmentToWatch(commandPayload)
            case .editMeal,
                 .deleteMeal:
                // c343: on the watch, which has the meals the loop counts (second tester, 19 December: an edit
                // and a delete from LoopFollow refused here)
                await forwardMealChangeToWatch(commandPayload)
            default:
                await logError(
                    "Command rejected: the Apple Watch is running the loop (watch mode). Boluses, meals and their changes, overrides and temp targets reach it; this command doesn't.",
                    payload: commandPayload
                )
            }
            return
        }

        switch commandPayload.commandType {
        case .bolus:
            try await handleBolusCommand(commandPayload)
        case .tempTarget:
            try await handleTempTargetCommand(commandPayload)
        case .cancelTempTarget:
            await cancelTempTarget(commandPayload)
        case .meal:
            try await handleMealCommand(commandPayload)
        case .startOverride:
            await handleStartOverrideCommand(commandPayload)
        case .cancelOverride:
            await handleCancelOverrideCommand(commandPayload)
        case .deleteMeal:
            try await handleDeleteMealCommand(commandPayload)
        case .editMeal:
            try await handleEditMealCommand(commandPayload)
        case .switchProfile:
            await handleSwitchProfileCommand(commandPayload)
        case .saveProfile:
            await handleSaveProfileCommand(commandPayload)
        case .deleteProfile:
            await handleDeleteProfileCommand(commandPayload)
        case .saveScheduledSwitches:
            await handleSaveScheduledSwitchesCommand(commandPayload)
        case .unknown:
            await logError(
                "Command rejected: unsupported command type.",
                payload: commandPayload,
                ack: RemoteCommandAck(commandId: commandPayload.commandId, mealId: commandPayload.mealId, result: .rejected)
            )
        }
    }
}

extension TrioRemoteControl {
    /// While the Apple Watch has the pump the phone can't dose: a remote bolus or meal goes on to the watch, which checks
    /// it against its own IOB, history and limits (the phone's are behind) and delivers it. The phone checks what only it
    /// knows (the fat and protein limits) first. The answer goes back to the sender.
    func forwardToWatch(_ payload: CommandPayload) async {
        let carbs = payload.carbs.map { Decimal($0) }
        let fat = payload.fat.map { Decimal($0) }
        let protein = payload.protein.map { Decimal($0) }
        switch payload.commandType {
        case .bolus:
            guard let amount = payload.bolusAmount, amount > 0 else {
                await logError("Command rejected: bolus amount is missing or invalid.", payload: payload)
                return
            }
        default:
            guard carbs != nil || fat != nil || protein != nil else {
                await logError("Command rejected: meal data is incomplete or invalid.", payload: payload)
                return
            }
            let limits = settings.settings
            if let carbs, carbs > limits.maxCarbs {
                await logError(
                    "Command rejected: carbs amount (\(carbs)g) exceeds the maximum allowed (\(limits.maxCarbs)g).",
                    payload: payload
                )
                return
            }
            if let fat, fat > limits.maxFat {
                await logError(
                    "Command rejected: fat amount (\(fat)g) exceeds the maximum allowed (\(limits.maxFat)g).",
                    payload: payload
                )
                return
            }
            if let protein, protein > limits.maxProtein {
                await logError(
                    "Command rejected: protein amount (\(protein)g) exceeds the maximum allowed (\(limits.maxProtein)g).",
                    payload: payload
                )
                return
            }
        }
        guard let manager = TrioApp.resolver.resolve(UntetheredPhoneManager.self) else {
            await logError("Command rejected: the Apple Watch is running the loop and can't be reached.", payload: payload)
            return
        }
        // the same id as the copy LoopFollow sends straight to the watch: the watch acts on whichever comes first
        let treatment = UntetheredRemoteTreatment(
            id: UntetheredRemoteTreatment.id(
                sentAt: payload.timestamp,
                commandType: payload.commandType.rawValue,
                bolus: payload.bolusAmount,
                carbs: payload.carbs,
                fat: payload.fat,
                protein: payload.protein
            ),
            sentAt: Date(timeIntervalSince1970: payload.timestamp),
            bolus: payload.bolusAmount,
            carbs: payload.commandType == .meal ? carbs : nil,
            fat: payload.commandType == .meal ? fat : nil,
            protein: payload.commandType == .meal ? protein : nil,
            carbsDate: payload.scheduledTime.map { Date(timeIntervalSince1970: $0) }
        )
        let order = WatchAnswerOrder()
        let answer = await manager.forwardRemoteTreatment(treatment) { [weak self] late in
            Task { await self?.reportLateWatchAnswer(late, payload: payload, order: order) }
        }
        await reportFirstWatchAnswer(answer, payload: payload, order: order)
    }

    /// An override or temp target while the watch has the pump: started or cancelled on the watch's own loop, which the
    /// phone takes over with the watch's history when it has the pump back.
    func forwardAdjustmentToWatch(_ payload: CommandPayload) async {
        let action: UntetheredRemoteAdjustment.Action
        switch payload.commandType {
        case .startOverride:
            guard let name = payload.overrideName, !name.isEmpty else {
                await logError("Command rejected: override name is missing.", payload: payload)
                return
            }
            action = .startOverride(name: name)
        case .tempTarget:
            guard let target = payload.target, let duration = payload.duration else {
                await logError("Command rejected: temp target data is incomplete or invalid.", payload: payload)
                return
            }
            action = .startTempTarget(targetMgdl: Decimal(target), minutes: Decimal(duration))
        case .cancelOverride:
            action = .cancelOverride
        default:
            action = .cancelTempTarget
        }
        guard let manager = TrioApp.resolver.resolve(UntetheredPhoneManager.self) else {
            await logError("Command rejected: the Apple Watch is running the loop and can't be reached.", payload: payload)
            return
        }
        let adjustment = UntetheredRemoteAdjustment(
            id: UntetheredRemoteAdjustment.id(
                sentAt: payload.timestamp,
                commandType: payload.commandType.rawValue,
                overrideName: payload.overrideName,
                target: payload.target,
                duration: payload.duration
            ),
            sentAt: Date(timeIntervalSince1970: payload.timestamp),
            action: action
        )
        await sendAdjustmentToWatch(adjustment, payload: payload)
    }

    /// Passes an adjustment to the watch and reports its answer; `meal` for a meal change: the id LoopFollow follows
    /// and the result it shows when the watch has done it.
    func sendAdjustmentToWatch(
        _ adjustment: UntetheredRemoteAdjustment,
        payload: CommandPayload,
        meal: (id: String, result: RemoteCommandAck.Result)? = nil
    ) async {
        guard let manager = TrioApp.resolver.resolve(UntetheredPhoneManager.self) else {
            await logError("Command rejected: the Apple Watch is running the loop and can't be reached.", payload: payload)
            return
        }
        let order = WatchAnswerOrder()
        let answer = await manager.forwardRemoteAdjustment(adjustment) { [weak self] late in
            Task { await self?.reportLateWatchAnswer(late, payload: payload, order: order, meal: meal) }
        }
        await reportFirstWatchAnswer(answer, payload: payload, order: order, meal: meal)
    }

    /// c325: the wait's own answer. A "no answer" is left out once the watch's late answer has come: on 14 December
    /// (third tester) the watch's answer reached the phone 1 s after the 25 s wait, and "processed (late answer)" and
    /// "No answer from the Apple Watch yet" went out in the same second, so LoopFollow showed the second, the carbs
    /// were sent again, and logged twice.
    private func reportFirstWatchAnswer(
        _ answer: UntetheredPhoneManager.RemoteTreatmentAnswer,
        payload: CommandPayload,
        order: WatchAnswerOrder,
        meal: (id: String, result: RemoteCommandAck.Result)? = nil
    ) async {
        if case .noAnswer = answer, await order.lateAnswerCame {
            debug(.remote, "Remote command: the watch's answer came just after the wait, no \"no answer\" sent")
        } else {
            await reportWatchAnswer(answer, payload: payload, late: false, meal: meal)
        }
        await order.firstReported()
    }

    /// The watch's answer after the wait: always after the wait's own answer went out, so it is the last one the
    /// sender sees.
    private func reportLateWatchAnswer(
        _ answer: UntetheredPhoneManager.RemoteTreatmentAnswer,
        payload: CommandPayload,
        order: WatchAnswerOrder,
        meal: (id: String, result: RemoteCommandAck.Result)? = nil
    ) async {
        await order.lateArrived()
        await order.untilFirstReported()
        await reportWatchAnswer(answer, payload: payload, late: true, meal: meal)
    }

    private func reportWatchAnswer(
        _ answer: UntetheredPhoneManager.RemoteTreatmentAnswer,
        payload: CommandPayload,
        late: Bool,
        meal: (id: String, result: RemoteCommandAck.Result)? = nil
    ) async {
        let doneAck = meal.map { RemoteCommandAck(commandId: payload.commandId, mealId: $0.id, result: $0.result) }
        let refusedAck = meal.map { RemoteCommandAck(commandId: payload.commandId, mealId: $0.id, result: .rejected) }
        switch answer {
        case .delivered(""):
            // the copy sent straight to the watch came first, and the watch answered the sender itself
            debug(.remote, "Remote command handled on the Apple Watch from its own push")
        case let .delivered(message):
            await logSuccess(
                "Remote command processed on the Apple Watch\(late ? " (late answer)" : ""). \(payload.humanReadableDescription())",
                payload: payload,
                customNotificationMessage: message,
                ack: doneAck
            )
        case let .refused(message):
            await logError(message, payload: payload, ack: refusedAck)
        case let .notSent(message):
            // c370: only for commands from the iPhone's screens; kept for completeness
            await logError(message, payload: payload, ack: refusedAck)
        case .noAnswer:
            // c386: with its own copy the watch answers the sender itself, and LoopFollow says so when no answer
            // comes at all ("No Confirmation From Trio", after 60 s). A failure from here would only contradict it:
            // on 26 December (fourth tester) 9 of 26 commands were done and answered by the watch, and this iPhone
            // still sent "Command Failed" for each
            if Self.watchGetsOwnCopy(of: payload.commandType) {
                info(.remote, "No answer from the Apple Watch to this iPhone in time; it had its own copy and answers the sender itself")
                return
            }
            // not a failure: the watch may still get it, and acts on it until the command is 10 minutes old
            await logError(Self.noWatchAnswerMessage(watchHadOwnCopy: false), payload: payload)
        }
    }
}

/// c325: one remote command passed to the watch: whether its late answer came, and the wait's own answer sent first.
actor WatchAnswerOrder {
    private(set) var lateAnswerCame = false
    private var firstDone = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    func lateArrived() { lateAnswerCame = true }

    func firstReported() {
        firstDone = true
        waiting.forEach { $0.resume() }
        waiting.removeAll()
    }

    func untilFirstReported() async {
        if firstDone { return }
        await withCheckedContinuation { waiting.append($0) }
    }
}

/// Runs operations one after another; each starts once the previous one has finished.
actor RemoteCommandQueue {
    private var tail: Task<Void, Never>?

    func run(_ operation: @escaping () async throws -> Void) async throws {
        let previous = tail
        let task = Task {
            await previous?.value
            try await operation()
        }
        tail = Task { _ = await task.result }
        try await task.value
    }
}

/// Commands handled recently, so a repeated command is answered without being enacted again.
///
/// A command with a `commandId` is identified by it for `retention`. A command without one is identified by its
/// send time, type and values for as long as its send time passes the time window check.
struct HandledRemoteCommands: Codable, Equatable {
    static let retention: TimeInterval = 24 * 60 * 60
    static let contentRetention: TimeInterval = TrioRemoteControl.timeWindow + TrioRemoteControl.futureTolerance

    private(set) var expiresAt: [String: Date] = [:]

    /// Records `key` until `date + retention` and returns true, or returns false when it is still recorded.
    mutating func markHandled(_ key: String, at date: Date, retention: TimeInterval = Self.retention) -> Bool {
        expiresAt = expiresAt.filter { $0.value > date }
        guard expiresAt[key] == nil else { return false }
        expiresAt[key] = date.addingTimeInterval(retention)
        return true
    }

    /// Whether a command with the same `commandId` was handled and is still recorded at `date`.
    func handledCommandId(of payload: CommandPayload, at date: Date) -> Bool {
        guard let commandId = payload.commandId, let expiry = expiresAt["id:" + commandId] else { return false }
        return expiry > date
    }

    /// Records `payload` and returns true, or returns false when the same command was already handled.
    mutating func markHandled(_ payload: CommandPayload, at date: Date) -> Bool {
        if let commandId = payload.commandId {
            return markHandled("id:" + commandId, at: date)
        }
        return markHandled(Self.contentKey(of: payload), at: date, retention: Self.contentRetention)
    }

    /// Send time, command type and every value the command carries.
    static func contentKey(of payload: CommandPayload) -> String {
        let values: [String] = [
            payload.commandType.rawValue,
            "\(payload.timestamp)",
            payload.bolusAmount.map { "\($0)" } ?? "-",
            payload.carbs.map(String.init) ?? "-",
            payload.fat.map(String.init) ?? "-",
            payload.protein.map(String.init) ?? "-",
            payload.target.map(String.init) ?? "-",
            payload.duration.map(String.init) ?? "-",
            payload.overrideName ?? "-",
            payload.scheduledTime.map { "\($0)" } ?? "-",
            payload.mealId ?? "-"
        ]
        return "content:" + values.joined(separator: "|")
    }
}

extension TrioRemoteControl.CommandType {
    /// Profile commands reject a repeated `command_id` with a reply, through `seenProfileCommands`
    var hasOwnReplayGuard: Bool {
        switch self {
        case .deleteProfile,
             .saveProfile,
             .saveScheduledSwitches,
             .switchProfile:
            return true
        default:
            return false
        }
    }
}

extension TrioRemoteControl.CommandType {
    /// The commands the watch takes while it runs the loop (watch mode); the rest are refused then.
    var reachesWatchInWatchMode: Bool {
        switch self {
        case .bolus,
             .cancelOverride,
             .cancelTempTarget,
             .deleteMeal,
             .editMeal,
             .meal,
             .startOverride,
             .tempTarget:
            return true
        case .deleteProfile,
             .saveProfile,
             .saveScheduledSwitches,
             .switchProfile,
             .unknown:
            return false
        }
    }
}
