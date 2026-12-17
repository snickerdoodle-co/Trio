import Foundation

/// AAPS exponential glucose smoothing, shared by the phone and the untethered watch so both feed the
/// algorithm the same values.
enum GlucoseSmoothing {
    /// c335: dev's UKF smoothing (`BaseFetchGlucoseManager.ukfSmoothed`, #1302) over plain readings, for the
    /// watch's loop, so a watch session doses from the same smoothed values as the phone: the same window after the
    /// newest gap of 12 min or more, the same rows (not a 38), raw floored at 39 while fewer than 4 readings follow
    /// a gap, the same rounding. `readings` oldest first; `smoother` carries what the filter learned between calls,
    /// as the phone's shared one does. nil where the phone writes nothing.
    static func ukfSmoothed(_ readings: [(date: Date?, glucose: Int)], smoother: UnscentedKalmanFilter) -> [Decimal?] {
        let minimumSmoothedGlucose: Decimal = 39
        let timestamps = readings.map { $0.date.map { Int64($0.timeIntervalSince1970 * 1000) } }
        let newestFirst = zip(readings, timestamps).reversed().compactMap { reading, ts in
            ts.map { InMemoryGlucoseValue(timestamp: $0, value: Double(reading.glucose)) }
        }
        let window = GlucoseBucketing.recentWindow(newestFirst)
        var values = [Decimal?](repeating: nil, count: readings.count)
        // a merge keeps the newest timestamp, so absorbed rows sit up to 2 min before the oldest point
        guard let oldest = window.last?.timestamp else { return values }
        let cutoff = oldest - 2 * 60000
        let rows = readings.indices.filter { (timestamps[$0] ?? .min) >= cutoff && readings[$0].glucose > 38 }
        guard rows.count >= 4 else {
            for i in rows { values[i] = max(Decimal(readings[i].glucose), minimumSmoothedGlucose) }
            return values
        }
        let grid = smoother.smooth(window)
        for i in rows {
            guard let ts = timestamps[i], let s = GlucoseBucketing.interpolatedSmoothed(at: ts, grid: grid) else { continue }
            values[i] = max(Decimal(s).rounded(toPlaces: 0), minimumSmoothedGlucose)
        }
        return values
    }

    /// Where the phone's `BaseFetchGlucoseManager` keeps the UKF's learned state; the grant hands it to the watch.
    static let ukfStateKey = "adaptiveSmoothing.ukfPersistedState"

    static var phoneUkfState: UnscentedKalmanFilter.PersistedState? {
        guard let saved = UserDefaults.standard.data(forKey: ukfStateKey) else { return nil }
        return try? JSONDecoder().decode(UnscentedKalmanFilter.PersistedState.self, from: saved)
    }

    /// Readings the phone smooths over: the last day, at most this many.
    static let maximumReadings = 350

    /// The smoothed values for `readings` (oldest first, CGM only, raw mg/dL). nil leaves a reading's
    /// stored smoothed value as it was.
    static func smoothed(
        _ readings: [(date: Date?, glucose: Int)],
        minimumWindowSize: Int = 4,
        maximumAllowedGapMinutes: Int = 12,
        xDripErrorGlucose: Int = 38,
        minimumSmoothedGlucose: Decimal = 39,
        firstOrderWeight: Decimal = 0.4,
        firstOrderAlpha: Decimal = 0.5,
        secondOrderAlpha: Decimal = 0.4,
        secondOrderBeta: Decimal = 1.0
    ) -> [Decimal?] {
        var result = [Decimal?](repeating: nil, count: readings.count)
        guard !readings.isEmpty else { return result }

        // Size of the valid most-recent window: walk adjacent pairs from newest to oldest.
        var validWindowCount = max(readings.count - 1, 0)
        for (recentOffset, pair) in zip(readings.dropFirst().reversed(), readings.dropLast().reversed()).enumerated() {
            let (newer, older) = pair
            guard let newerDate = newer.date, let olderDate = older.date else { continue }

            let gapMinutesRounded = Int((newerDate.timeIntervalSince(olderDate) / 60.0).rounded())
            if gapMinutesRounded >= maximumAllowedGapMinutes {
                validWindowCount = recentOffset + 1 // include the more recent reading
                break
            }
            // Ported from AAPS: 38 mg/dL may represent an xDrip error state.
            if newer.glucose == xDripErrorGlucose {
                validWindowCount = recentOffset // exclude this 38 value
                break
            }
        }

        let windowStart = readings.count - validWindowCount

        // Not enough recent contiguous readings to smooth: only the recent window falls back to raw.
        guard validWindowCount >= minimumWindowSize else {
            for index in windowStart ..< readings.count {
                result[index] = max(Decimal(readings[index].glucose), minimumSmoothedGlucose)
            }
            return result
        }

        let window = Array(readings[windowStart...])
        guard window.count >= 2 else { return result }

        // 1st order
        var firstOrder: [Decimal] = []
        var firstOrderCurrent = Decimal(window[0].glucose)
        firstOrder.append(firstOrderCurrent)
        for sample in window.dropFirst() {
            firstOrderCurrent = firstOrderCurrent + firstOrderAlpha * (Decimal(sample.glucose) - firstOrderCurrent)
            firstOrder.append(firstOrderCurrent)
        }

        // 2nd order
        var secondOrder: [Decimal] = []
        var previousSmoothed = Decimal(window[0].glucose)
        var previousDelta = Decimal(window[1].glucose - window[0].glucose)
        secondOrder.append(previousSmoothed)
        for sample in window.dropFirst() {
            let next = secondOrderAlpha * Decimal(sample.glucose)
                + (1 - secondOrderAlpha) * (previousSmoothed + previousDelta)
            let nextDelta = secondOrderBeta * (next - previousSmoothed) + (1 - secondOrderBeta) * previousDelta
            previousSmoothed = next
            previousDelta = nextDelta
            secondOrder.append(next)
        }

        for (offset, (first, second)) in zip(firstOrder, secondOrder).enumerated() {
            let blended = firstOrderWeight * first + (1 - firstOrderWeight) * second
            // nearest integer, ties away from zero
            result[windowStart + offset] = max(blended.rounded(toPlaces: 0), minimumSmoothedGlucose)
        }
        return result
    }
}
