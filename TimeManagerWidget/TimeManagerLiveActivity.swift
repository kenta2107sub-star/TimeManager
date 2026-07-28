import ActivityKit
import WidgetKit
import SwiftUI

/// Live Activityのロック画面・Dynamic Island UIを定義する（FR-13・FR-18）。
/// モックでは`Activity.request()`等の起動コードは実装せず、`PreviewProvider`でUIのみを確認する。
/// デザイン：「絵日記帳」— ロック画面上の日記の栞。誓いの言葉は朱書きで表示する。
struct TimeManagerActivityAttributes: ActivityAttributes {
    public struct ContentState: Codable, Hashable {
        var remainingMinutes: Int
        var pledge: String?
    }

    var title: String
}

struct TimeManagerLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: TimeManagerActivityAttributes.self) { context in
            LockScreenView(attributes: context.attributes, state: context.state)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    OathMark()
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text("残り\(context.state.remainingMinutes)分")
                        .foregroundStyle(Color.appInkMuted)
                }
                DynamicIslandExpandedRegion(.center) {
                    Text(context.attributes.title)
                        .font(.appFont(.body))
                        .foregroundStyle(Color.appInk)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    if let pledge = context.state.pledge {
                        Text("「\(pledge)」")
                            .font(.appFont(.caption, weight: .regular))
                            .foregroundStyle(Color.appLeafText)
                    }
                }
            } compactLeading: {
                OathMark()
            } compactTrailing: {
                Text("\(context.state.remainingMinutes)分")
            } minimal: {
                OathMark()
            }
        }
    }
}

private struct LockScreenView: View {
    let attributes: TimeManagerActivityAttributes
    let state: TimeManagerActivityAttributes.ContentState

    private var progress: Double {
        Double(max(0, 30 - state.remainingMinutes)) / 30
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                HStack(spacing: 6) {
                    OathMark()
                    Text(attributes.title)
                        .font(.appFont(.body))
                        .foregroundStyle(Color.appInk)
                }
                Spacer()
                Text("残り\(state.remainingMinutes)分")
                    .font(.appFont(.footnote, weight: .regular).monospacedDigit())
                    .foregroundStyle(Color.appInkMuted)
            }

            ZStack(alignment: .leading) {
                Rectangle()
                    .fill(Color.appInkFaint)
                    .frame(height: 1)
                InkStrokeShape(progress: progress)
                    .fill(Color.appLeaf)
            }
            .frame(height: 6)

            if let pledge = state.pledge {
                Text("「\(pledge)」")
                    .font(.appFont(.footnote, weight: .regular))
                    .foregroundStyle(Color.appLeafText)
            }
        }
        .padding()
        .background(Color.appPaper)
    }
}

@available(iOS 16.2, *)
struct TimeManagerLiveActivity_Previews: PreviewProvider {
    static let attributes = TimeManagerActivityAttributes(title: MockData.liveActivityTitle)
    static let stateWithPledge = TimeManagerActivityAttributes.ContentState(
        remainingMinutes: MockData.liveActivityRemainingMinutes,
        pledge: MockData.pledgeGenerationResult
    )
    static let stateWithoutPledge = TimeManagerActivityAttributes.ContentState(
        remainingMinutes: MockData.liveActivityRemainingMinutes,
        pledge: nil
    )

    static var previews: some View {
        attributes
            .previewContext(stateWithPledge, viewKind: .content)
            .previewDisplayName("誓いあり")
        attributes
            .previewContext(stateWithoutPledge, viewKind: .content)
            .previewDisplayName("誓いなし")
    }
}
