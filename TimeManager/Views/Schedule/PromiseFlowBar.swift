import SwiftUI

/// 約束の1日の流れ（基本設計12-1）。知らせ・開始・終了・アプリ休みを、時刻の順に並べる
struct PromiseFlowBar: View {
    let flow: PromiseFlow

    var body: some View {
        VStack(spacing: 6) {
            HStack(alignment: .top, spacing: 2) {
                ForEach(Array(flow.steps.enumerated()), id: \.offset) { _, step in
                    VStack(spacing: 2) {
                        mark(step.kind).frame(height: 34)
                        Text(step.text).font(.appFont(.footnote).monospacedDigit()).foregroundStyle(Color.appInk).lineLimit(1).minimumScaleFactor(0.6)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .background(alignment: .top) {
                Capsule().fill(Color.appInkFaint).frame(height: 4).padding(.horizontal, 24).padding(.top, 15)
            }
            if let lockEnd = flow.lockEnd {
                GeometryReader { geometry in
                    // 開始の印の真下から始める
                    let index = CGFloat(flow.steps.firstIndex { $0.kind == .start } ?? 0)
                    let leading = geometry.size.width * index / CGFloat(max(1, flow.steps.count))
                    HStack {
                        Image(systemName: "lock").font(.system(size: 12, weight: .medium))
                        Spacer(minLength: 4)
                        Text(lockEnd).font(.appFont(.footnote).monospacedDigit()).lineLimit(1).minimumScaleFactor(0.7)
                    }
                    .foregroundStyle(Color.appButtonText)
                    .padding(.horizontal, 8)
                    .frame(width: geometry.size.width - leading, height: 22)
                    .background(Color.appNightText, in: Capsule())
                    .offset(x: leading)
                }
                .frame(height: 22)
            }
        }
        // 図なので、文字を大きくしすぎると並びが崩れる。同じ内容を読み上げの文でも伝える
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .settingCard()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(flow.description)
    }

    @ViewBuilder
    private func mark(_ kind: PromiseFlow.Step.Kind) -> some View {
        switch kind {
        case .start: circle(flow.needsCode ? "barcode.viewfinder" : "flag", isFilled: true)
        case .notice, .followUp: circle("bell")
        case .end: circle("stop")
        case .nag:
            HStack(spacing: 1) { ForEach(0..<3, id: \.self) { _ in Image(systemName: "bell").font(.system(size: 13, weight: .medium)) } }
                .foregroundStyle(Color.appDuskText).padding(.horizontal, 4).frame(height: 34).background(Color.appCard)
        }
    }

    private func circle(_ symbol: String, isFilled: Bool = false) -> some View {
        Image(systemName: symbol).font(.system(size: 16, weight: .medium))
            .foregroundStyle(isFilled ? Color.appButtonText : Color.appLeafText)
            .frame(width: 34, height: 34)
            .background(isFilled ? Color.appButton : Color.appLeafFaint, in: Circle())
    }
}
