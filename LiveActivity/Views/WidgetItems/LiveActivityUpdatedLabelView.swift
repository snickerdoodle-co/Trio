import Foundation
import SwiftUI
import WidgetKit

struct LiveActivityUpdatedLabelView: View {
    @Environment(\.isWatchOS) var isWatchOS

    var context: ActivityViewContext<LiveActivityAttributes>
    var isDetailedLayout: Bool

    private var dateFormatter: DateFormatter {
        let formatter = DateFormatter()
        formatter.dateStyle = .none
        formatter.timeStyle = .short
        return formatter
    }

    var body: some View {
        updatedLabel
    }

    @ViewBuilder private var updatedLabel: some View {
        let time = Text("\((context.state.date != nil) ? dateFormatter.string(from: context.state.date!) : "--")")
        // in watch mode the time is the watch's last loop, marked with a small watch (after dnzxy's watch mode)
        let dateText = context.state.watchMode == true ? Text(Image(systemName: "applewatch")) + Text(" ") + time : time

        if isWatchOS, isDetailedLayout {
            dateText
                .font(.callout)
                .foregroundStyle(context.isStale ? .red.opacity(0.6) : .primary)
                .strikethrough(context.isStale, pattern: .solid, color: .red.opacity(0.6))
                .minimumScaleFactor(0.5)
                .lineLimit(1)

        } else if isWatchOS {
            dateText
                .font(.subheadline)
                .bold()
                .foregroundStyle(context.isStale ? .red.opacity(0.6) : .secondary)
                .strikethrough(context.isStale, pattern: .solid, color: .red.opacity(0.6))

        } else if isDetailedLayout {
            VStack {
                dateText
                    .font(.title3)
                    .bold()
                    .foregroundStyle(context.isStale ? .red.opacity(0.6) : .primary)
                    .strikethrough(context.isStale, pattern: .solid, color: .red.opacity(0.6))

                Text("Updated")
                    .font(.subheadline)
                    .foregroundStyle(.primary)
            }
        } else {
            HStack {
                Text("Updated:")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)

                dateText
                    .font(.subheadline)
                    .bold()
                    .foregroundStyle(context.isStale ? .red.opacity(0.6) : .secondary)
                    .strikethrough(context.isStale, pattern: .solid, color: .red.opacity(0.6))
            }
        }
    }
}
