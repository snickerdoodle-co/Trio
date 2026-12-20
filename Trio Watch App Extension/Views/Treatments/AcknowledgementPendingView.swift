import SwiftUI
import WatchKit

struct AcknowledgementPendingView: View {
    @Binding var navigationPath: NavigationPath
    let state: WatchState
    @Binding var shouldNavigateToRoot: Bool

    var trioBackgroundColor = LinearGradient(
        gradient: Gradient(colors: [Color.bgDarkBlue, Color.bgDarkerDarkBlue]),
        startPoint: .top,
        endPoint: .bottom
    )

    var statusIcon: some View {
        switch state.acknowledgementStatus {
        case .pending:
            return Image(systemName: "progress.indicator").foregroundStyle(Color.secondary)
        case .success:
            return Image(systemName: "checkmark.circle").foregroundStyle(Color.loopGreen)
        case .failure:
            return Image(systemName: "xmark").foregroundStyle(Color.loopRed)
        }
    }

    /// After this long without an answer the screen offers a way out: the request goes on, its answer still comes.
    private static let closeAfter: TimeInterval = 15

    @State private var showsClose = false

    /// Nothing to show: no answer pending, no banner, no meal-and-bolus step, no question about failed safety checks.
    private var isIdle: Bool {
        !state.isMealBolusCombo && !state.showAcknowledgmentBanner && !state.showCommsAnimation
            && state.pendingBolusOverride == nil
    }

    private func returnToRoot() {
        guard !navigationPath.isEmpty else { return }
        navigationPath.removeLast(navigationPath.count)
    }

    var body: some View {
        Group {
            if let pendingBolusOverride = state.pendingBolusOverride {
                BolusOverrideConfirmationView(
                    navigationPath: $navigationPath,
                    state: state,
                    pendingBolusOverride: pendingBolusOverride
                )
            } else {
                VStack {
                    if state.isMealBolusCombo {
                        ProgressView()
                        Text(state.mealBolusStep.rawValue).multilineTextAlignment(.center)
                    } else if state.showAcknowledgmentBanner {
                        statusIcon.padding()
                        Text(state.acknowledgmentMessage).multilineTextAlignment(.center)
                            .foregroundStyle(state.acknowledgementStatus == .failure ? Color.loopRed : Color.primary)
                    } else if state.showCommsAnimation {
                        ProgressView()
                        Text("Processing…")
                    }
                    if showsClose {
                        Button(String(localized: "Close", comment: "Leave the screen waiting for a bolus or carbs answer")) {
                            returnToRoot()
                        }
                        .buttonStyle(.bordered)
                        .padding(.top, 8)
                    }
                }
                .padding()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .navigationBarBackButtonHidden(true)
        .toolbar(.hidden)
        .background(trioBackgroundColor)
        // WatchState times out a missing answer by showing a banner (beginAwaitingAcknowledgment), so every
        // request ends here. A timer in this view never started: the flag is already true when the view appears.
        .onChange(of: state.showAcknowledgmentBanner) { _, newValue in
            // The carbs of an entry are acknowledged on their own, so their banner can end while the user
            // is being asked to confirm the bolus
            if !newValue, state.pendingBolusOverride == nil {
                // Navigate back to the root when acknowledgment banner disappears
                returnToRoot()
            }
        }
        // By what is shown, not only by changes: a change seen in the background is missed. The answer can come and
        // go while the wrist is down (26 October, second tester: "Bolus started." at 16:39:27, the app in the
        // background at 16:39:29, the banner gone the same second), and back in front the screen stayed an empty
        // blue with no way out. "Processing" is set before this screen opens, so its 5-second timeout never ran,
        // and an untethered bolus waits for the pod without a limit. Paused while the app is suspended, this goes on
        // when it's back in front.
        .task {
            let opened = Date()
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                let waited = Date().timeIntervalSince(opened)
                if isIdle, waited >= 1.5 {
                    returnToRoot()
                    return
                }
                if waited >= Self.closeAfter, !state.showAcknowledgmentBanner { showsClose = true }
            }
        }
        .onDisappear {
            state.shouldNavigateToRoot = true
            state.pendingBolusOverride = nil
        }
    }
}

/// Shown when the phone blocked a bolus on a safety check the user may bolus through, as on the main bolus screen.
/// The user confirms with the digital crown again, always at the slower step, before the bolus is sent back.
private struct BolusOverrideConfirmationView: View {
    @Binding var navigationPath: NavigationPath
    let state: WatchState
    let pendingBolusOverride: PendingBolusOverride

    @State private var confirmationProgress: Double = 0
    @FocusState private var isCrownFocused: Bool

    var body: some View {
        let bolusAmount = Double(truncating: pendingBolusOverride.amount as NSNumber)

        VStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(Color.orange)

            Text(pendingBolusOverride.reason)
                .font(.footnote)
                .multilineTextAlignment(.center)
                .minimumScaleFactor(0.7)

            if state.pendingBolusCarbs > 0 {
                Text("\(state.pendingBolusCarbs) g carbs are logged.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }

            HStack {
                Text("Bolus")
                Spacer()
                Text(String(format: "%.2f \(String(localized: "U", comment: "Insulin unit"))", bolusAmount))
                    .bold()
                    .foregroundStyle(Color.insulin)
            }.padding(.horizontal)

            ProgressView(value: confirmationProgress, total: 1.0)
                .tint(confirmationProgress >= 1.0 ? .orange : .gray)
                .padding(.horizontal)

            Text("To bolus anyway, dial crown.").font(.footnote)

            Button("Cancel") {
                let carbs = state.pendingBolusCarbs
                state.pendingBolusCarbs = 0
                state.pendingBolusOverride = nil
                guard carbs > 0 else {
                    navigationPath.removeLast(navigationPath.count)
                    return
                }
                // the meal stays logged: said, so it isn't entered again; the banner's end goes back to the root
                state.acknowledgementStatus = .success
                state.acknowledgmentMessage = String(localized: "\(carbs) g carbs logged, no bolus given.")
                state.showAcknowledgmentBanner = true
                let message = state.acknowledgmentMessage
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
                    // c350: a newer banner shown meanwhile stays
                    guard state.acknowledgmentMessage == message else { return }
                    state.showAcknowledgmentBanner = false
                }
            }
            .buttonStyle(.bordered)
        }
        .padding(.horizontal)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .focusable(true)
        .focused($isCrownFocused)
        .digitalCrownRotation(
            $confirmationProgress,
            from: 0.0,
            through: 1.0,
            by: 0.05,
            sensitivity: .medium,
            isContinuous: false,
            isHapticFeedbackEnabled: true
        )
        .onAppear {
            isCrownFocused = true
            WKInterfaceDevice.current().play(.notification)
        }
        .onChange(of: confirmationProgress) { _, newValue in
            if newValue >= 1.0 {
                WKInterfaceDevice.current().play(.success)

                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                    // Shows "Processing…" and the phone's answer, or a banner if nothing could be sent
                    state.sendBolusRequest(pendingBolusOverride.amount, confirming: pendingBolusOverride)
                }
            } else if newValue > 0 {
                WKInterfaceDevice.current().play(.click)
            }
        }
    }
}
