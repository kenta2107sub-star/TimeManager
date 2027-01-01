import FamilyControls
import SwiftUI

/// 約束の流れ（基本設計14-3）。時刻の順に、そのとき画面に出るものの小さな絵を並べる。
/// 知らせは吹き出し、開始とストップは本物と同じ形のボタン、アプリ休みは右の縦の帯
struct PromiseFlowBar: View {
    let flow: PromiseFlow
    /// 休みにするアプリ
    let apps: FamilyActivitySelection

    var body: some View {
        PromiseFlowFigure(flow: flow, apps: apps)
            // 図なので、文字を大きくしすぎると並びが崩れる。同じ内容を読み上げの文でも伝える
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
            .settingCard()
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(flow.description)
    }
}

/// 図の中身。行の高さも上の文字の上限に合わせるため、外の部品と分けてある
private struct PromiseFlowFigure: View {
    let flow: PromiseFlow
    let apps: FamilyActivitySelection
    /// 帯の始まりを「開始」の行にそろえるため、行の高さは同じにする
    @ScaledMetric(relativeTo: .subheadline) private var rowHeight: CGFloat = 46

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            VStack(spacing: 0) {
                ForEach(Array(flow.steps.enumerated()), id: \.offset) { _, step in row(step) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let lockEnd = flow.lockEnd {
                restBand(until: lockEnd, height: rowHeight * CGFloat(flow.lockRows.count)).padding(.top, rowHeight * CGFloat(flow.lockRows.lowerBound))
            }
        }
    }

    private func row(_ step: PromiseFlow.Step) -> some View {
        let isButton = step.kind == .start || step.kind == .end
        return HStack(spacing: 8) {
            Text(step.time).font(.appFont(.subheadline).monospacedDigit()).foregroundStyle(Color.appInk).lineLimit(1).minimumScaleFactor(0.7)
                .frame(width: rowHeight, alignment: .trailing)
            ZStack {
                Rectangle().fill(Color.appInkFaint).frame(width: 3)
                Circle().fill(isButton ? Color.appLeaf : .appOutline).frame(width: isButton ? 15 : 11, height: isButton ? 15 : 11)
            }
            .frame(width: 15)
            mock(step)
            Spacer(minLength: 0)
        }
        .frame(height: rowHeight)
    }

    @ViewBuilder
    private func mock(_ step: PromiseFlow.Step) -> some View {
        switch step.kind {
        case .start: button(step.text, symbol: flow.needsCode ? "barcode.viewfinder" : nil)
        case .end: button(step.text, symbol: nil)
        case .notice, .followUp: bubble(step.text, bells: 1)
        case .nag: bubble(step.text, bells: flow.nagTimes)
        }
    }

    private func button(_ title: String, symbol: String?) -> some View {
        HStack(spacing: 6) {
            if let symbol { Image(systemName: symbol).font(.system(size: 14, weight: .medium)) }
            Text(title).font(.appFont(.subheadline)).lineLimit(1).minimumScaleFactor(0.7)
        }
        .foregroundStyle(Color.appButtonText)
        .padding(.horizontal, 16).padding(.vertical, 8)
        .background(Color.appButton, in: Capsule())
    }

    /// 知らせの吹き出し。ベルの数は、始めるまでに鳴る回数（6つまで）
    private func bubble(_ text: String, bells: Int) -> some View {
        HStack(spacing: 6) {
            HStack(spacing: -6) {
                ForEach(0..<min(6, max(1, bells)), id: \.self) { index in
                    Image(systemName: "bell").font(.system(size: 13, weight: .medium)).opacity(index == 0 ? 1 : index < 3 ? 0.75 : 0.5)
                }
            }
            Text(text).font(.appFont(.subheadline)).lineLimit(1).minimumScaleFactor(0.6)
        }
        .foregroundStyle(Color.appLeafText)
        .padding(.horizontal, 10).padding(.vertical, 7)
        .background(Color.appLeafFaint, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    /// アプリが休みになる間。入るだけの絵と、終わりの時刻を出す
    private func restBand(until end: String, height: CGFloat) -> some View {
        // 2行だけのときは、絵を小さくして1つは見せる
        let isShort = height < 110, icon: CGFloat = isShort ? 22 : 26, spacing: CGFloat = isShort ? 3 : 6, targets = apps.sortedTargets
        let room = isShort ? 1 : Int((height - 64) / (icon + spacing))
        // 全部入らないときは、最後の1つ分を「+N」に使う
        let shown = targets.count <= room ? targets.count : room - 1
        return VStack(spacing: spacing) {
            Image(systemName: AppSymbol.rest).font(.system(size: 15, weight: .medium))
            ForEach(targets.prefix(shown), id: \.self) { LockTargetIcon(target: $0, size: icon) }
            if targets.count > shown { Text("+\(targets.count - shown)").font(.appFont(.caption)) }
            Spacer(minLength: 0)
            Text("〜\(end)").font(.appFont(.caption).monospacedDigit()).lineLimit(1).minimumScaleFactor(0.6)
        }
        .foregroundStyle(Color.appButtonText)
        .padding(.vertical, 10)
        .frame(width: 54, height: height)
        .background(Color.appNightText, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}
