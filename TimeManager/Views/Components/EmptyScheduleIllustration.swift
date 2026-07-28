import SwiftUI

/// 予定が0件の状態で表示する手作りベクターイラスト（SF Symbolsではなく`Canvas`/`Path`で描画）。
/// 「白紙の帳面」— まだ何も記されていない罫線・一日の糸・これから捺すはずの空の印影。
/// SCR-03（本日の予定なし）・SCR-05（この日の予定なし）で共通利用する。
struct EmptyScheduleIllustration: View {
    var size: CGFloat = 120

    var body: some View {
        Canvas { context, canvasSize in
            let w = canvasSize.width
            let h = canvasSize.height

            // 帳面の空きページ（薄い罫線）
            for (index, ratio) in [0.28, 0.5, 0.72].enumerated() {
                var line = Path()
                let y = h * ratio
                let sway: CGFloat = index.isMultiple(of: 2) ? 1.5 : -1.5
                line.move(to: CGPoint(x: w * 0.26, y: y))
                line.addQuadCurve(
                    to: CGPoint(x: w * 0.95, y: y + sway),
                    control: CGPoint(x: w * 0.6, y: y - sway)
                )
                context.stroke(line, with: .color(.appInkFaint), style: StrokeStyle(lineWidth: 1.2, lineCap: .round))
            }

            // 一日の糸（縦にたわむ墨線）
            var thread = Path()
            thread.move(to: CGPoint(x: w * 0.13, y: h * 0.06))
            thread.addCurve(
                to: CGPoint(x: w * 0.13, y: h * 0.94),
                control1: CGPoint(x: w * 0.09, y: h * 0.35),
                control2: CGPoint(x: w * 0.17, y: h * 0.65)
            )
            context.stroke(thread, with: .color(.appInkMuted), style: StrokeStyle(lineWidth: 1.4, lineCap: .round))

            // 空の印影（これから記す予定の場所）
            let sealSide = w * 0.32
            let sealRect = CGRect(x: w * 0.5, y: h * 0.34, width: sealSide, height: sealSide)
            context.stroke(
                Path(ellipseIn: sealRect),
                with: .color(.appLeaf),
                style: StrokeStyle(lineWidth: 1.6, dash: [4, 4])
            )

            // 印影の中の「＋」
            var plus = Path()
            let sealCenter = CGPoint(x: sealRect.midX, y: sealRect.midY)
            let arm = sealSide * 0.28
            plus.move(to: CGPoint(x: sealCenter.x - arm, y: sealCenter.y))
            plus.addLine(to: CGPoint(x: sealCenter.x + arm, y: sealCenter.y))
            plus.move(to: CGPoint(x: sealCenter.x, y: sealCenter.y - arm))
            plus.addLine(to: CGPoint(x: sealCenter.x, y: sealCenter.y + arm))
            context.stroke(plus, with: .color(.appLeaf), style: StrokeStyle(lineWidth: 1.6, lineCap: .round))

            // ページの上に顔を出す太陽（からし色）
            let sunCenter = CGPoint(x: w * 0.4, y: h * 0.12)
            let sunRadius = w * 0.07
            context.fill(
                Path(ellipseIn: CGRect(
                    x: sunCenter.x - sunRadius, y: sunCenter.y - sunRadius,
                    width: sunRadius * 2, height: sunRadius * 2
                )),
                with: .color(.appMustard)
            )
            for i in 0..<8 {
                let angle = CGFloat(i) * .pi / 4
                var ray = Path()
                ray.move(to: CGPoint(
                    x: sunCenter.x + cos(angle) * sunRadius * 1.5,
                    y: sunCenter.y + sin(angle) * sunRadius * 1.5
                ))
                ray.addLine(to: CGPoint(
                    x: sunCenter.x + cos(angle) * sunRadius * 2.1,
                    y: sunCenter.y + sin(angle) * sunRadius * 2.1
                ))
                context.stroke(ray, with: .color(.appMustard), style: StrokeStyle(lineWidth: 1.4, lineCap: .round))
            }

            // ぷかぷか浮かぶ雲（昼空の青）
            let cloudBase = CGPoint(x: w * 0.78, y: h * 0.14)
            var cloud = Path()
            cloud.addEllipse(in: CGRect(x: cloudBase.x - w * 0.12, y: cloudBase.y - h * 0.03, width: w * 0.24, height: h * 0.07))
            cloud.addEllipse(in: CGRect(x: cloudBase.x - w * 0.07, y: cloudBase.y - h * 0.075, width: w * 0.11, height: h * 0.09))
            context.fill(cloud, with: .color(.appDay.opacity(0.45)))
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

#Preview {
    EmptyScheduleIllustration()
        .padding()
        .background(Color.appPaper)
}
