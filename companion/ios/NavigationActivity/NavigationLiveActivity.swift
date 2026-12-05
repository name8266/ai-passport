import ActivityKit
import SwiftUI
import WidgetKit

@main
struct ViceGridNavigationActivityBundle: WidgetBundle {
    var body: some Widget { NavigationLiveActivity() }
}

struct NavigationLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: NavigationActivityAttributes.self) { context in
            let details = Details(context)
            HStack(spacing: 14) {
                details.glyph(size: 23)
                    .frame(width: 47, height: 47)
                    .background(.white.opacity(0.09), in: RoundedRectangle(cornerRadius: 14))
                VStack(alignment: .leading, spacing: 4) {
                    Text(details.kind)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    Text(details.title)
                        .font(.headline.weight(.semibold))
                        .lineLimit(1)
                }
                Spacer(minLength: 6)
                if let distance = details.distance {
                    Text(distance)
                        .font(.title3.weight(.semibold).monospacedDigit())
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .foregroundStyle(.white)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .foregroundStyle(.white)
            .activityBackgroundTint(ViceAtmosphere.ink)
            .activitySystemActionForegroundColor(.white)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(details.accessibilityText)
        } dynamicIsland: { context in
            let details = Details(context)
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    details.glyph(size: 23)
                        .frame(minWidth: 36, minHeight: 38)
                }
                DynamicIslandExpandedRegion(.center) {
                    Text(details.title)
                        .font(.headline)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    if let distance = details.distance {
                        Text(distance)
                            .font(.subheadline.weight(.semibold).monospacedDigit())
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                    }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    Text(details.kind)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            } compactLeading: {
                details.glyph(size: 14)
                    .accessibilityLabel(details.title)
            } compactTrailing: {
                Text(details.compact)
                    .font(.caption2.weight(.semibold).monospacedDigit())
                    .minimumScaleFactor(0.75)
                    .lineLimit(1)
                    .accessibilityLabel(details.distance ?? details.title)
            } minimal: {
                details.glyph(size: 14)
                    .accessibilityLabel(details.accessibilityText)
            }
            .keylineTint(details.tint)
        }
    }
}

private struct Details {
    private let state: NavigationActivityAttributes.ContentState
    private let simulated: Bool

    init(_ context: ActivityViewContext<NavigationActivityAttributes>) {
        // Clock-driven invalidation works even when the app is suspended or killed.
        state = context.isStale ? .waiting : context.state
        simulated = context.attributes.simulated
    }

    var kind: String { simulated ? "模拟导航" : "汽车导航" }

    var tint: Color {
        state.mode == .guiding
            ? ViceAtmosphere.mint
            : ViceAtmosphere.mutedText
    }

    var title: String {
        switch state.mode {
        case .paused: return "模拟已暂停"
        case .waiting: return simulated ? "等待模拟指引" : "等待定位"
        case .guiding:
            switch state.maneuver {
            case .left: return "左转"
            case .right: return "右转"
            case .straight: return "直行"
            case .arrive: return "即将到达"
            case .complex: return "复杂路口"
            case nil: return "等待指引"
            }
        }
    }

    private var symbol: String {
        switch state.mode {
        case .paused: return "pause.fill"
        case .waiting: return "location.slash"
        case .guiding:
            switch state.maneuver {
            case .left: return "arrow.turn.up.left"
            case .right: return "arrow.turn.up.right"
            case .straight: return "arrow.up"
            case .arrive: return "flag.checkered"
            case .complex: return "arrow.triangle.branch"
            case nil: return "location.slash"
            }
        }
    }

    var distance: String? {
        guard state.mode == .guiding, let meters = state.meters, meters >= 0 else { return nil }
        if meters >= 1_000 {
            return (Double(meters) / 1_000).formatted(.number.precision(.fractionLength(0...1))) + " 公里"
        }
        return "\(meters) 米"
    }

    var compact: String {
        guard state.mode == .guiding, let meters = state.meters, meters >= 0 else {
            return state.mode == .paused ? "暂停" : "等待"
        }
        if meters >= 1_000 {
            return (Double(meters) / 1_000).formatted(.number.precision(.fractionLength(0...1))) + "公里"
        }
        return "\(meters)米"
    }

    var accessibilityText: String {
        [kind, title, distance].compactMap { $0 }.joined(separator: "，")
    }

    func glyph(size: CGFloat) -> some View {
        Image(systemName: symbol)
            .font(.system(size: size, weight: .bold))
            .foregroundStyle(tint)
    }
}
