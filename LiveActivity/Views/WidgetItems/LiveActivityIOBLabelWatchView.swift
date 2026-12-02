import Foundation
import SwiftUI
import WidgetKit

struct LiveActivityIOBLabelWatchView: View {
    var context: ActivityViewContext<LiveActivityAttributes>
    var additionalState: LiveActivityAttributes.ContentAdditionalState

    private var bolusFormatter: NumberFormatter {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.maximumFractionDigits = 1
        return formatter
    }

    var body: some View {
        (
            // watch mode: the phone's insulin on board lags the watch's doses (c215)
            Text(context.state.watchMode == true ? "--" : bolusFormatter.string(from: additionalState.iob as NSNumber) ?? "--")
                .fontWeight(.bold) +
                Text(" ") + Text(String(localized: "U", comment: "Insulin unit"))
        )
        .font(.callout)
        .foregroundStyle(context.isStale || context.state.watchMode == true ? Color.secondary : Color("Insulin"))
        .strikethrough(context.isStale && context.state.watchMode != true, pattern: .solid, color: .red.opacity(0.6))
        .minimumScaleFactor(0.5)
        .lineLimit(1)
    }
}
