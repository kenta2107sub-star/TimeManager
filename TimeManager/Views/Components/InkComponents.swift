import SwiftUI

/// 「墨と朱の帳面」デザインで共用する手描き風シェイプ群（SCR-03・SCR-06）。
/// いずれも直線・正円ではなく、筆で引いたようなわずかな揺らぎ・かすれ・たわみを持つ。

/// わずかに波打つ手描き風の罫線。帳面の区切り線・下線として使う。
struct InkRule: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let y = rect.midY
        path.move(to: CGPoint(x: rect.minX, y: y + 0.4))
        path.addQuadCurve(
            to: CGPoint(x: rect.midX, y: y - 0.8),
            control: CGPoint(x: rect.minX + rect.width * 0.25, y: y + 1.1)
        )
        path.addQuadCurve(
            to: CGPoint(x: rect.maxX, y: y + 0.5),
            control: CGPoint(x: rect.minX + rect.width * 0.75, y: y - 1.2)
        )
        return path
    }
}

/// 円相（禅の一筆円）。`progress` の分だけ筆が走り、筆の入りは太く、終端は自然に細る。
/// 全体実施率の表示に使う。円形ゲージの代替であり、目盛り・トラックは持たない。
struct EnsoShape: Shape {
    var progress: Double

    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let clamped = min(max(progress, 0), 1)
        guard clamped > 0.005 else { return path }

        let center = CGPoint(x: rect.midX, y: rect.midY)
        let maxWidth = min(rect.width, rect.height) * 0.10
        let radius = min(rect.width, rect.height) / 2 - maxWidth * 0.7
        let startAngle = -CGFloat.pi / 2 - 0.5
        // 100%でも一筆書きらしくわずかに閉じない（円相の「結び」）
        let sweep = 2 * CGFloat.pi * 0.96 * clamped
        let steps = max(Int(120 * clamped), 4)

        var outerPoints: [CGPoint] = []
        var innerPoints: [CGPoint] = []
        for i in 0...steps {
            let t = CGFloat(i) / CGFloat(steps)
            let angle = startAngle + sweep * t
            let taper = 0.95 - 0.62 * t
            let wobble = 1 + 0.20 * sin(t * 21 + 1.3)
            let width = max(maxWidth * taper * wobble, 0.8)
            let jitteredRadius = radius * (1 + 0.015 * sin(t * 8 + 0.6))
            let outerR = jitteredRadius + width / 2
            let innerR = jitteredRadius - width / 2
            outerPoints.append(CGPoint(x: center.x + cos(angle) * outerR, y: center.y + sin(angle) * outerR))
            innerPoints.append(CGPoint(x: center.x + cos(angle) * innerR, y: center.y + sin(angle) * innerR))
        }
        path.move(to: outerPoints[0])
        for point in outerPoints.dropFirst() { path.addLine(to: point) }
        for point in innerPoints.reversed() { path.addLine(to: point) }
        path.closeSubpath()
        return path
    }
}

/// アプリ休みの行の下に付ける棒。いっぱいになると終わり。休みの間は夜の色にする
struct LockProgressBar: View {
    let fraction: Double
    let isResting: Bool

    var body: some View {
        GeometryReader { geometry in
            Capsule().fill(Color.appInkFaint)
                .overlay(alignment: .leading) {
                    Capsule().fill(isResting ? Color.appNightText : .appLeaf).frame(width: geometry.size.width * min(1, max(0, fraction)))
                }
        }
        .frame(height: 6)
        .accessibilityHidden(true)
    }
}

/// 実施率の円相リング。表示のたびに一筆で描かれ、描き終わりに数字がぽんっと弾む。
/// `rate`が`nil`（該当する予定が1件もない）場合は「-」を表示し、円相は0%の空の状態にする。
/// SCR-06（振り返り）・SCR-03（ホーム、2026-07-22追加）で共用する。
struct EnsoRateView: View {
    let rate: Int?
    var diameter: CGFloat = 148

    @State private var progress: Double = 0
    @State private var numberPopped = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var numberFontSize: CGFloat { diameter * 0.27 }

    var body: some View {
        ZStack {
            Circle().inset(by: 4).stroke(Color.appInkFaint, lineWidth: 6)
            EnsoShape(progress: progress).fill(Color.appLeaf)
            Group {
                if let rate {
                    HStack(alignment: .firstTextBaseline, spacing: 1) {
                        Text("\(rate)")
                            .font(.appFont(fixed: numberFontSize, weight: .bold))
                        Text("%")
                            .font(.appFont(.footnote))
                    }
                } else {
                    Text("-")
                        .font(.appFont(fixed: numberFontSize, weight: .bold))
                }
            }
            .foregroundStyle(Color.appInk)
            .scaleEffect(numberPopped || reduceMotion ? 1 : 0.4)
            .opacity(numberPopped ? 1 : 0)
        }
        .frame(width: diameter, height: diameter)
        .onAppear {
            withAnimation(reduceMotion ? nil : .easeOut(duration: 1.1).delay(0.15)) {
                progress = Double(rate ?? 0) / 100
            }
            withAnimation(
                reduceMotion
                    ? .easeOut(duration: 0.3).delay(0.5)
                    : .spring(response: 0.45, dampingFraction: 0.55).delay(0.85)
            ) {
                numberPopped = true
            }
        }
    }
}

/// 横に走る一筆の墨線。`progress` の分の長さまで描かれ、末端が自然に細る。
/// カテゴリ別・スケジュール別実施率の表示に使う。棒グラフの代替であり、軸・目盛りは持たない。
struct InkStrokeShape: Shape {
    var progress: Double

    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let clamped = min(max(progress, 0), 1)
        guard clamped > 0.01, rect.width > 0 else { return path }

        let length = rect.width * clamped
        let midY = rect.midY
        let maxHeight = rect.height
        let steps = max(Int(length / 5), 3)

        var topPoints: [CGPoint] = []
        var bottomPoints: [CGPoint] = []
        for i in 0...steps {
            let t = CGFloat(i) / CGFloat(steps)
            let x = length * t
            let startTaper = min(1, t * 9 + 0.35)
            let endTaper = min(1, (1 - t) * 5 + 0.2)
            let wobble = 0.62 + 0.28 * sin(t * 15 + 2.2)
            let half = max(maxHeight * wobble * startTaper * endTaper / 2, 0.4)
            let drift = maxHeight * 0.06 * sin(t * 9)
            topPoints.append(CGPoint(x: x, y: midY - half + drift))
            bottomPoints.append(CGPoint(x: x, y: midY + half + drift))
        }
        path.move(to: topPoints[0])
        for point in topPoints.dropFirst() { path.addLine(to: point) }
        for point in bottomPoints.reversed() { path.addLine(to: point) }
        path.closeSubpath()
        return path
    }
}

#Preview("円相・墨線・罫線") {
    VStack(spacing: 32) {
        EnsoShape(progress: 0.87)
            .fill(Color.appInk)
            .frame(width: 150, height: 150)
        InkStrokeShape(progress: 0.7)
            .fill(Color.appInk)
            .frame(height: 8)
        InkStrokeShape(progress: 0.35)
            .fill(Color.appLeaf)
            .frame(height: 8)
        InkRule()
            .stroke(Color.appInkFaint, style: StrokeStyle(lineWidth: 1.2, lineCap: .round))
            .frame(height: 4)
    }
    .padding(32)
    .background(Color.appPaper)
}
