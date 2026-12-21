import Charts
import SwiftUI
import WatchKit

struct TrioMainWatchView: View {
    @Environment(\.scenePhase) private var scenePhase
    /// Extended Untethered Mode shows its minimal screen on each wrist raise until tapped.
    @State private var showsFullApp = false
    /// Since when Trio is inactive (wrist turned, a notification); 20 s of it bring the minimal screen back.
    @State private var glanceInactiveSince: Date?
    @Environment(\.scenePhase) private var glanceScenePhase
    @State private var state = WatchState.shared
    @State private var untethered = UntetheredWatchManager.shared
    /// Watch mode's sheet, from a long press on the bubble.
    @State private var showWatchModeSheet = false
    @State private var showingSnoozeOptions = false

    // Pages in order: bubble, chart (with the alarm bell, which replaces the alarm page: 29 November), devices (pump
    // and sensor lifetime), untethered mode's status page (start, hand back, history, the log), the watch's own G7
    // reader (its switch), and last, while it loops, the watch's own loop status.
    private let devicesPage = 2
    /// Untethered mode off on the phone: no status page, but a session still running keeps it.
    private var showsUntethered: Bool { state.untetheredMode || untethered.isActive }
    private var statusPage: Int { devicesPage + 1 }
    /// The watch's own loop status, while it loops.
    private var watchSensorPage: Int { (showsUntethered ? statusPage : devicesPage) + 1 }
    /// Last, while it loops.
    private var loopPage: Int? { untethered.isActive ? watchSensorPage + 1 : nil }
    private var lastPage: Int { loopPage ?? watchSensorPage }

    /// While the watch runs the pod and the sensor, the Devices page shows them as the watch sees them.
    private var ownDevices: WatchOwnDevices? {
        guard untethered.isActive else { return nil }
        return WatchOwnDevices(
            reservoir: watchPumpReservoir(untethered.pumpManager) ?? untethered.data.reservoir,
            expiresAt: watchPumpExpiresAt(untethered.pumpManager),
            activatedAt: watchPumpActivatedAt(untethered.pumpManager),
            sensorExpiresAt: watchCGMExpiresAt(untethered.cgmManager)
        )
    }

    // misc
    @State private var currentPage: Int = 0
    /// Scrubbing the chart with the crown (see GlucoseChartView).
    @State private var isScrubbingChart = false
    @State private var chartScrubSteps = 0.0
    @State private var showingTempTargetSheet = false

    // view visbility
    @State private var showingTreatmentMenuSheet: Bool = false
    @State private var showingOverrideSheet: Bool = false
    // navigation flag for meal bolus combo
    @State private var continueToBolus = false
    @State private var navigationPath = NavigationPath()

    // treatments
    @State private var selectedTreatment: TreatmentOption?

    /// Ticks the bubble's staleness and the switch to the watch's own readings.
    @State private var now = Date()
    private static let ticker = Timer.publish(every: 30, on: .main, in: .common).autoconnect()

    /// The bubble is dated by its newest reading, the watch's own included; without readings, by the last update.
    private var isReadingDated: Bool {
        guard let newestReading = state.glucoseValues.last?.date else { return isWatchStateDated }
        return now.timeIntervalSince(newestReading) > 6 * 60
    }

    var isWatchStateDated: Bool {
        // If `lastWatchStateUpdate` is nil, treat as "dated"
        guard let lastUpdateTimestamp = state.lastWatchStateUpdate else { return true }
        // Return true if last update older than 5 min, so 1 loop cycle
        return now.timeIntervalSince1970 - lastUpdateTimestamp > 5 * 60
    }

    /// Treatments and IOB/COB rely on the phone's data, unless the watch runs the loop itself.
    private var isPhoneDataUnusable: Bool {
        !untethered.isActive && (isWatchStateDated || isSessionUnreachable)
    }

    /// Left of the bubble: the phone while it syncs; the watch with waves while its link to the sensor is up; the
    /// watch alone while the bubble shows a fresh reading of its own, not merely a sensor it was given. The watch is
    /// yellow while the sensor needs a look (warmup, grace period, an unreliable reading), red once it has failed or
    /// expired, and then always shown.
    private var linkIndicator: (symbol: String, waves: Bool, tint: Color)? {
        if state.showSyncingAnimation { return ("iphone.radiowaves.left.and.right", true, .primary) }
        let host = WatchCGMHost.shared
        let tint = host.sensorHasEnded ? Color.loopRed : host.hasSensorProblem ? Color.yellow : .primary
        if host.isTalkingToSensor { return ("applewatch.radiowaves.left.and.right", true, tint) }
        if state.newestReadingIsOwn || host.hasSensorProblem { return ("applewatch", false, tint) }
        return nil
    }

    /// The phone sends its state after each loop, so it is often a few seconds past 5 min old: the loop's age is
    /// counted on for two cycles before it counts as unknown.
    private var isPhoneStateDated: Bool {
        guard let lastUpdate = state.lastWatchStateUpdate else { return true }
        return now.timeIntervalSince1970 - lastUpdate > 10 * 60
    }

    var isSessionUnreachable: Bool {
        guard let session = state.session else {
            return true // No session at all => unreachable
        }
        // Return true if not .activated OR not reachable
        return session.activationState != .activated
    }

    // Active adjustment indicator
    private func isAdjustmentActive<T>(for presets: [T], predicate: (T) -> Bool) -> Bool {
        let sortedPresets = presets.sorted { predicate($0) && !predicate($1) }
        return !sortedPresets.isEmpty && sortedPresets.first(where: predicate) != nil
    }

    private var isTempTargetActive: Bool {
        isAdjustmentActive(for: state.tempTargetPresets) { $0.isEnabled }
    }

    private var isOverrideActive: Bool {
        isAdjustmentActive(for: state.overridePresets) { $0.isEnabled }
    }

    private var trioBackgroundColor = LinearGradient(
        gradient: Gradient(colors: [Color.bgDarkBlue, Color.bgDarkerDarkBlue]),
        startPoint: .top,
        endPoint: .bottom
    )

    var body: some View {
        Group {
            if untethered.isKeptAwake, state.glanceEnabled, !showsFullApp {
                UntetheredGlanceView(state: state, manager: untethered) {
                    // The pages change while the minimal screen shows (a session's loop page comes and goes), and the
                    // full app's own corrections only run while it is on screen: a page that no longer existed opened
                    // as an empty screen with no way out (25 October, second user). A tap opens the untethered page,
                    // with the hand-back, which is what it is usually for.
                    currentPage = showsUntethered ? statusPage : 0
                    showsFullApp = true
                }
            } else {
                fullApp
            }
        }
        // c359: a tap on a Trio complication opens the first page, with the +, from wherever the app was left; the
        // minimal screen, when it shows, stays as it is
        .onOpenURL { url in
            guard url.scheme == "trio-watch", url.host == "main" else { return }
            navigationPath = NavigationPath()
            currentPage = 0
        }
        .onChange(of: glanceScenePhase) { _, phase in
            // back to the minimal screen once the app has been away for a while, not at every brief inactive moment
            // (a turned wrist, a notification): the way to the hand-back button must not close behind you
            if phase == .background { showsFullApp = false }
            if phase == .active { glanceInactiveSince = nil }
            if phase == .inactive {
                let since = Date()
                glanceInactiveSince = since
                DispatchQueue.main.asyncAfter(deadline: .now() + 20) {
                    if glanceInactiveSince == since { showsFullApp = false }
                }
            }
        }
    }

    private var fullApp: some View {
        NavigationStack(path: $navigationPath) {
            TabView(selection: $currentPage) {
                // Page 1: Current glucose trend in "BG bobble"
                ZStack {
                    // Re-evaluated every 15 s: "stale" and "the watch has a newer
                    // reading" depend on the clock, not only on new data, so the
                    // bubble switches as soon as the reading ages out. Stale by the reading's age, not the
                    // state's: a state the phone sends without a new reading doesn't make an old one fresh.
                    TimelineView(.periodic(from: .now, by: 15)) { _ in
                        GlucoseTrendView(
                            state: state,
                            rotationDegrees: rotationDegrees,
                            isWatchStateDated: isReadingDated || isSessionUnreachable
                        )
                    }
                    // watch mode starts here (25 November: it belongs to the watch); a long press, then the crown
                    .onLongPressGesture(minimumDuration: 0.5) {
                        guard showsUntethered else { return }
                        WKInterfaceDevice.current().play(.click)
                        showWatchModeSheet = true
                    }

                    // a pending meal-time reminder: a small alarm clock right of the bubble; a tap shows the time left
                    // and offers to cancel it
                    if state.pendingMealReminderAt != nil {
                        MealReminderButton(state: state)
                            .position(
                                x: WKInterfaceDevice.current().screenBounds.width - 20,
                                y: (WKInterfaceDevice.current().screenBounds.height / 4) - 7 // level with the syncing sign on the left
                            )
                    }

                    if let linkIndicator {
                        Image(systemName: linkIndicator.symbol)
                            .symbolRenderingMode(.palette)
                            .foregroundStyle(linkIndicator.tint, Color.tabBar, Color.clear)
                            .symbolEffect(.variableColor.iterative, options: .repeating, isActive: linkIndicator.waves)
                            .position(
                                x: 20,
                                y: (WKInterfaceDevice.current().screenBounds.height / 4) -
                                    7 // Font .body == 14, so half of default size for the SF Symbol image
                            )
                    }
                }.tag(0)

                // Page 2: Glucose chart
                GlucoseChartView(
                    state: state,
                    glucoseValues: state.glucoseValues,
                    isScrubbing: $isScrubbingChart,
                    scrubSteps: $chartScrubSteps
                )
                .tag(1)

                // Page 3: pump and sensor lifetime (EJM0/Trio's Devices page, Elias Maurer)
                PeripheralsView(
                    state: state,
                    isWatchStateDated: isWatchStateDated || isSessionUnreachable,
                    own: ownDevices
                )
                .tag(devicesPage)

                if showsUntethered {
                    UntetheredStatusView(manager: untethered).tag(statusPage)
                }
                // the watch reading the sensor itself (`WatchCGMHost`)
                WatchSensorView(state: state)
                    .tag(watchSensorPage)

                // Last, while it loops: the watch's own loop status
                if let loopPage {
                    UntetheredLoopStatusView(manager: untethered).tag(loopPage)
                }
            }
            .onChange(of: untethered.isActive) { _, isActive in
                // to the status page as a session starts, and from the loop page to it as the session ends
                if isActive || currentPage == watchSensorPage + 1 { currentPage = statusPage }
            }
            // the pairing note is on the status page
            .onChange(of: untethered.isPairingSensor) { _, isPairing in
                if isPairing { currentPage = statusPage }
            }
            // the loop page goes with the session; stay on the status page, not on none
            .onChange(of: lastPage) { _, _ in
                if currentPage > lastPage { currentPage = lastPage }
            }
            .onChange(of: showsUntethered) { _, _ in
                if currentPage > lastPage { currentPage = lastPage }
            }
            .onAppear {
                // a page left over from before the minimal screen, or from another set of pages, shows nothing
                if currentPage < 0 || currentPage > lastPage { currentPage = 0 }
                /// Hard reset variables when main view appears
                /// Reset `bolusAmount` and `recommendedBolus` to ensure no stale / old value is set when user opens bolus input or meal combo the next time.
                state.bolusAmount = 0
                state.recommendedBolus = 0
            }
            .background(trioBackgroundColor)
            .tabViewStyle(.verticalPage)
            .digitalCrownRotation($currentPage.doubleBinding(), from: 0, through: Double(lastPage), by: 1)
            .modifier(ChartScrubEnd(isScrubbing: $isScrubbingChart, scrubSteps: $chartScrubSteps, currentPage: currentPage))
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    VStack {
                        Image(systemName: "syringe.fill")
                            .font(.system(size: 15))
                            .foregroundStyle(Color.insulin)

                        Text(isPhoneDataUnusable ? "--" : state.iob ?? "--")
                            .foregroundStyle(isWatchStateDated ? Color.secondary : Color.white)
                            .frame(alignment: .leading)
                            .minimumScaleFactor(0.5)
                    }.font(.caption2)
                        // in watch mode a tap opens the watch's insulin history (after dnzxy's watch mode)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            if UntetheredWatchManager.shared.isActive { navigationPath.append(UntetheredHistoryView.Kind.insulin) }
                        }
                }

                ToolbarItem(placement: .topBarTrailing) {
                    VStack {
                        Image(systemName: "fork.knife")
                            .font(.system(size: 15))
                            .foregroundStyle(Color.orange)

                        Text(isPhoneDataUnusable ? "--" : state.cob ?? "--")
                            .foregroundStyle(isPhoneDataUnusable ? Color.secondary : Color.white)
                            .frame(alignment: .trailing)
                            .minimumScaleFactor(0.5)
                    }.font(.caption2)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            if UntetheredWatchManager.shared.isActive { navigationPath.append(UntetheredHistoryView.Kind.carbs) }
                        }
                }

                ToolbarItemGroup(placement: .bottomBar) {
                    if currentPage == 0 {
                        // treatments, overrides and temp targets on the first page only; the chart gets the room.
                        // The Watch Usage Mode (#1694) leaves out what the phone doesn't allow from the watch.
                        if state.watchUsageMode.allowsAdjustments {
                            Button {
                                showingOverrideSheet = true
                            } label: {
                                Image(systemName: "clock.arrow.2.circlepath")
                                    .foregroundStyle(Color.primary, isOverrideActive ? Color.primary : Color.purple)
                            }
                            .tint(isOverrideActive ? Color.purple : nil)
                            .disabled(isPhoneDataUnusable)
                        }

                        // while the watch's pump delivers a bolus, the button stops it, whatever the usage mode
                        if state.watchUsageMode.allowsTreatments || untethered.isBolusing {
                            Button {
                                if untethered.isBolusing {
                                    untethered.cancelBolus()
                                } else {
                                    showingTreatmentMenuSheet = true
                                }
                            } label: {
                                Image(systemName: untethered.isBolusing ? "square.fill" : "plus")
                                    .foregroundStyle(Color.bgDarkerDarkBlue)
                            }
                            .controlSize(.large)
                            .buttonStyle(WatchOSButtonStyle(deviceType: state.deviceType))
                            .overlay {
                                if untethered.isBolusing { BolusProgressRing(window: untethered.bolusWindow) }
                            }
                            .disabled(!untethered.isBolusing && isPhoneDataUnusable)
                        }

                        if state.watchUsageMode.allowsAdjustments {
                            Button {
                                showingTempTargetSheet = true
                            } label: {
                                Image(systemName: "target")
                                    .foregroundStyle(isTempTargetActive ? Color.primary : Color.loopGreen.opacity(0.75))
                            }
                            .tint(isTempTargetActive ? Color.loopGreen.opacity(0.75) : nil)
                            .disabled(isPhoneDataUnusable)
                        }
                    } else if currentPage == 1 {
                        // the alarm bell under the chart: snoozed or not at a glance, one tap from the snooze choices
                        Button {
                            showingSnoozeOptions = true
                        } label: {
                            TimelineView(.periodic(from: .now, by: 15)) { context in
                                let minutes = max(Int(ceil(state.snoozeUntilDate.timeIntervalSince(context.date) / 60)), 0)
                                HStack(spacing: 3) {
                                    Image(systemName: minutes > 0 ? "bell.slash.fill" : "bell.fill")
                                    if minutes > 0 {
                                        Text(minutes < 120 ? "\(minutes) m" : "\((minutes + 30) / 60) h")
                                            .font(.caption2).fontWeight(.bold).fontDesign(.rounded)
                                    }
                                }
                                .foregroundStyle(minutes > 0 ? Color.secondary : Color.primary)
                            }
                        }
                        .accessibilityLabel(Text("Alarms"))
                        .accessibilityHint(Text(String(localized: "Opens snooze options", comment: "Accessibility hint")))
                    }
                }
            }
            .sheet(isPresented: $showingSnoozeOptions) {
                AlarmSnoozeOptionsView(state: state) { showingSnoozeOptions = false }
            }
            .fullScreenCover(isPresented: $showingTreatmentMenuSheet) {
                TreatmentMenuView(deviceType: state.deviceType, selectedTreatment: $selectedTreatment) {
                    handleTreatmentSelection()
                }
                .onAppear {
                    // reset the conditional navigation flag when opening
                    continueToBolus = false
                }
            }
            .sheet(isPresented: $showWatchModeSheet) {
                WatchModeSheet(manager: untethered) { currentPage = statusPage }
            }
            .sheet(isPresented: $showingOverrideSheet) {
                OverridePresetsView(
                    state: state,
                    overridePresets: state.overridePresets
                ) {
                    showingOverrideSheet = false
                    navigationPath.append(NavigationDestinations.acknowledgmentPending)
                }
            }
            .sheet(isPresented: $showingTempTargetSheet) {
                TempTargetPresetsView(
                    state: state,
                    tempTargetPresets: state.tempTargetPresets
                ) {
                    showingTempTargetSheet = false
                    navigationPath.append(NavigationDestinations.acknowledgmentPending)
                }
            }
            .navigationDestination(for: UntetheredHistoryView.Kind.self) { kind in
                UntetheredHistoryView(manager: UntetheredWatchManager.shared, kind: kind)
            }
            .navigationDestination(for: NavigationDestinations.self) { destination in
                switch destination {
                case .acknowledgmentPending:
                    AcknowledgementPendingView(
                        navigationPath: $navigationPath,
                        state: state,
                        shouldNavigateToRoot: $state.shouldNavigateToRoot
                    )
                case .carbsInput:
                    CarbsInputView(
                        navigationPath: $navigationPath,
                        state: state,
                        continueToBolus: continueToBolus
                    )
                case .bolusInput:
                    BolusInputView(
                        navigationPath: $navigationPath,
                        state: state
                    )
                case .bolusConfirm:
                    BolusConfirmationView(
                        navigationPath: $navigationPath,
                        state: state,
                        bolusAmount: $state.bolusAmount,
                        confirmationProgress: $state.confirmationProgress
                    )
                }
            }
            .onChange(of: navigationPath) { _, newPath in
                if newPath.isEmpty {
                    // Reset conditional view navigation when returning to root view
                    continueToBolus = false
                    // Back on the main screen, so no entry is in progress
                    state.clearEntry()
                }
            }
            .onChange(of: scenePhase) { _, newPhase in
                // the ages tick every 30 s, and not at all while the app is in the background
                if newPhase == .active { now = Date() }
                // An entry left for more than 2 min (wrist down, app in the background) is
                // cleared and the input screens are closed, so a stale amount can't be confirmed
                if newPhase == .active, state.expireStaleEntry() {
                    navigationPath = NavigationPath()
                }
            }
            .onChange(of: state.watchUsageMode) { _, newMode in
                // Close screens for actions the new mode no longer allows, instead of letting the user
                // complete them only to have the phone reject the request
                if !newMode.allowsTreatments {
                    showingTreatmentMenuSheet = false
                    navigationPath.removeLast(navigationPath.count)
                }
                if !newMode.allowsAdjustments {
                    showingOverrideSheet = false
                    showingTempTargetSheet = false
                }
            }
        }
        .ignoresSafeArea()
        .onReceive(Self.ticker) { now = $0 }
    }

    /// The trend arrow's angle, derived from the current trend rather than kept in view state: kept state started at
    /// 0 (flat) and changed only with the trend, so a view built after the trend arrived pointed flat (EJM0 4ff274a).
    private var rotationDegrees: Double {
        switch state.trend {
        case "TripleUp",
             "DoubleUp",
             "SingleUp":
            return -90
        case "FortyFiveUp":
            return -45
        case "FortyFiveDown":
            return 45
        case "TripleDown",
             "DoubleDown",
             "SingleDown":
            return 90
        default:
            return 0
        }
    }

    private func handleTreatmentSelection() {
        showingTreatmentMenuSheet = false // Dismiss the sheet

        guard let treatment = selectedTreatment else { return }

        switch treatment {
        case .meal:
            navigationPath.append(NavigationDestinations.carbsInput)
        case .bolus:
            // Reset carbs amount when directly going to bolus input
            state.carbsAmount = 0
            navigationPath.append(NavigationDestinations.bolusInput)
        case .mealBolusCombo:
            continueToBolus = true // Explicitely set subsequent view navigation
            navigationPath.append(NavigationDestinations.carbsInput)
        }
    }
}

#Preview {
    TrioMainWatchView()
}

/// Ends the chart's scrubbing (GlucoseChartView), which then hands the crown back to the pages: after 10 seconds
/// without a turn, or on leaving the chart page. A tap on the chart ends it too. Turning back past now no longer ends
/// it: the rest of that turn paged away from the chart (dnzxy, 3 December); the scrub stops at now instead.
struct ChartScrubEnd: ViewModifier {
    @Binding var isScrubbing: Bool
    @Binding var scrubSteps: Double
    let currentPage: Int

    func body(content: Content) -> some View {
        content
            .onChange(of: currentPage) { _, page in
                if page != 1, isScrubbing { stop() }
            }
            // restarts with every turn; 10 s still ends it
            .task(id: isScrubbing ? scrubSteps : -2) {
                guard isScrubbing else { return }
                try? await Task.sleep(for: .seconds(10))
                if !Task.isCancelled, isScrubbing { stop() }
            }
    }

    private func stop() {
        withAnimation { isScrubbing = false }
        scrubSteps = 0
    }
}

/// The pending meal-time reminder on the first page, the phone's or the watch's own: a small alarm clock right of the
/// bubble, gone once it has rung. A tap shows how long until it rings and asks whether to cancel it, so a brush of
/// the screen cancels nothing.
struct MealReminderButton: View {
    let state: WatchState
    @State private var showsReminder = false
    @State private var shownAt = Date()

    var body: some View {
        TimelineView(.periodic(from: .now, by: 15)) { context in
            if let fireAt = state.pendingMealReminderAt, fireAt > context.date {
                Button {
                    shownAt = Date()
                    showsReminder = true
                } label: {
                    Image(systemName: "alarm.fill")
                        .font(.system(size: 15))
                        .foregroundStyle(.orange)
                        .padding(8)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(label(until: fireAt, now: context.date))
            }
        }
        .confirmationDialog(
            state.pendingMealReminderAt.map { label(until: $0, now: shownAt) }
                ?? String(localized: "Meal-time reminder", comment: "Watch: the pending meal-time reminder"),
            isPresented: $showsReminder,
            titleVisibility: .visible
        ) {
            Button(String(localized: "Cancel Reminder", comment: "Watch: cancel the pending meal-time reminder"), role: .destructive) {
                state.cancelMealTimeReminder()
            }
            Button(String(localized: "Keep", comment: "Watch: keep the pending meal-time reminder"), role: .cancel) {}
        }
    }

    private func label(until fireAt: Date, now: Date) -> String {
        let minutes = Int((fireAt.timeIntervalSince(now) / 60).rounded(.up))
        return minutes <= 1
            ? String(localized: "Meal-time reminder in 1 min", comment: "Watch: meal-time reminder countdown")
            : String(localized: "Meal-time reminder in \(minutes) min", comment: "Watch: meal-time reminder countdown")
    }
}
