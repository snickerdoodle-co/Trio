import Foundation
import SwiftUI
import WidgetKit

struct LiveActivityBGLabelView: View {
    var context: ActivityViewContext<LiveActivityAttributes>
    var additionalState: LiveActivityAttributes.ContentAdditionalState
    var glucoseColor: Color = .primary

    var body: some View {
        Text(context.state.shownBG)
            .fontWeight(.bold)
            .font(.title3)
            .foregroundStyle(context.isStale || context.state.isUnsure ? .secondary : glucoseColor)
            .strikethrough(context.isStale && !context.state.isUnsure, pattern: .solid, color: .red.opacity(0.6))
    }
}
