import SwiftUI

/// 「絵日記帳」デザインの見た目のみの部品群（Haptics等に依存しないため、
/// `TimeManagerWidget`ターゲット（WG-01）とも共有する。SCR-03・SCR-04・SCR-05・SCR-06・SCR-08・
/// WG-01で共用）。

// MARK: - 時間帯

/// 一日の時間帯。スケジュールの開始時刻や現在時刻から求め、色・アイコンを提供する。
enum DayPhase: Hashable {
    case dawn, day, dusk, night

    static func from(hour: Int) -> DayPhase {
        switch hour {
        case 5..<10: return .dawn
        case 10..<16: return .day
        case 16..<19: return .dusk
        default: return .night
        }
    }

    /// "HH:mm" 形式の時刻文字列から求める。
    static func from(timeString: String) -> DayPhase {
        from(hour: Int(timeString.prefix(2)) ?? 12)
    }

    var symbolName: String {
        switch self {
        case .dawn: return "sunrise.fill"
        case .day: return "sun.max.fill"
        case .dusk: return "sunset.fill"
        case .night: return "moon.stars.fill"
        }
    }

    var shapeColor: Color {
        switch self {
        case .dawn: return .appDawn
        case .day: return .appDay
        case .dusk: return .appDusk
        case .night: return .appNight
        }
    }

    var textColor: Color {
        switch self {
        case .dawn: return .appDawnText
        case .day: return .appDayText
        case .dusk: return .appDuskText
        case .night: return .appNightText
        }
    }

    /// 空のグラデーション（上→下）。`SkyScene`の挿絵と、SCR-10の3Dの庭の背後に敷く空で共用する
    /// （2026-07-24の3D拡張で追加。それまで`SkyScene`のprivateだった配色を切り出したもの）。
    var skyGradient: [Color] {
        let hexes: [String]
        switch self {
        case .dawn: hexes = ["#FFD9E0", "#FFECB3"]
        case .day: hexes = ["#A8D8F0", "#DCF0F8"]
        case .dusk: hexes = ["#F98C6B", "#C9556B"]
        case .night: hexes = ["#232A54", "#3D4A7A"]
        }
        return hexes.map { Color(hex: $0) }
    }
}

// MARK: - 空のイラスト

/// 時間帯と天気に応じた空の一枚絵。日記帳に貼られた挿絵として使う。
/// 雲はゆっくり流れ、太陽の光は回り、鳥が横切り（夜は流れ星が流れ）、雨の日は雨が降る。
/// （Widget Extension内ではWidgetKitのレンダリング仕様上、継続的なアニメーションは動かず
/// 静止画として表示される。コード自体は問題なくコンパイル・表示される）
struct SkyScene: View {
    enum Weather { case sunny, cloudy, rainy }

    var phase: DayPhase = .day
    var weather: Weather = .sunny

    @State private var drift = false
    @State private var spin = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geo in
            ZStack {
                LinearGradient(colors: skyColors, startPoint: .top, endPoint: .bottom)

                if phase == .night {
                    moon
                        .position(x: geo.size.width * 0.78, y: geo.size.height * 0.32)
                    stars(in: geo.size)
                    if !reduceMotion {
                        shootingStar(in: geo.size)
                    }
                } else if weather != .rainy {
                    sun
                        .opacity(weather == .cloudy ? 0.55 : 1)
                        .position(
                            x: geo.size.width * (phase == .dusk ? 0.74 : 0.22),
                            y: geo.size.height * (phase == .dusk ? 0.52 : 0.32)
                        )
                    if !reduceMotion {
                        flyingBird(in: geo.size)
                    }
                }

                hills(in: geo.size)

                CloudPuff(color: cloudColor)
                    .position(x: geo.size.width * 0.62, y: geo.size.height * 0.3)
                    .offset(x: drift ? 10 : -10)
                    .animation(driftAnimation(duration: 13), value: drift)

                CloudPuff(scale: 0.65, color: cloudColor.opacity(0.85))
                    .position(x: geo.size.width * 0.35, y: geo.size.height * 0.5)
                    .offset(x: drift ? -8 : 8)
                    .animation(driftAnimation(duration: 17), value: drift)

                if weather == .cloudy || weather == .rainy {
                    CloudPuff(scale: 0.85, color: cloudColor)
                        .position(x: geo.size.width * 0.18, y: geo.size.height * 0.28)
                        .offset(x: drift ? 6 : -6)
                        .animation(driftAnimation(duration: 15), value: drift)
                }

                if weather == .rainy {
                    rain(in: geo.size)
                }
            }
        }
        .onAppear {
            drift = true
            spin = true
        }
        .accessibilityHidden(true)
    }

    private func driftAnimation(duration: Double) -> Animation? {
        reduceMotion ? nil : .easeInOut(duration: duration).repeatForever(autoreverses: true)
    }

    /// 朝焼け（dawn）と夕暮れ（dusk）は、以前はどちらも近いオレンジ系で見分けがつかなかったため
    /// 朝＝淡いピンク〜金、夕＝濃いコーラル〜バラ色、とはっきり区別できる配色にしている（2026-07-22修正）
    private var skyColors: [Color] {
        if phase == .day, weather == .rainy {
            return ["#B9C6CE", "#DDE5E9"].map { Color(hex: $0) }
        }
        return phase.skyGradient
    }

    private var cloudColor: Color {
        switch (phase, weather) {
        case (_, .rainy): return Color(hex: "#8E9BA6")
        case (.night, _): return Color(hex: "#5E6A96")
        case (.dusk, _): return Color(hex: "#FBE3C9")
        default: return .white
        }
    }

    private var sun: some View {
        ZStack {
            ForEach(0..<8, id: \.self) { i in
                Capsule()
                    .fill(Color(hex: "#FFD34D"))
                    .frame(width: 2.5, height: 7)
                    .offset(y: -20)
                    .rotationEffect(.degrees(Double(i) * 45))
            }
            .rotationEffect(.degrees(spin ? 360 : 0))
            .animation(
                reduceMotion ? nil : .linear(duration: 45).repeatForever(autoreverses: false),
                value: spin
            )

            Circle()
                .fill(Color(hex: "#FFD34D"))
                .frame(width: 26, height: 26)
        }
    }

    private var moon: some View {
        ZStack {
            Circle()
                .fill(Color(hex: "#F4E9B8"))
                .frame(width: 26, height: 26)
            Circle()
                .fill(skyColors[0])
                .frame(width: 22, height: 22)
                .offset(x: 8, y: -4)
        }
    }

    /// 羽ばたきながら空を横切る鳥。
    private func flyingBird(in size: CGSize) -> some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            let crossing = t.truncatingRemainder(dividingBy: 11) / 11
            let flap = sin(t * 10) * 0.5 + 0.5
            BirdShape(flap: flap)
                .stroke(Color.appInk.opacity(0.5), style: StrokeStyle(lineWidth: 1.4, lineCap: .round))
                .frame(width: 14, height: 8)
                .position(
                    x: size.width * (-0.08 + 1.16 * crossing),
                    y: size.height * (0.2 + 0.05 * sin(crossing * .pi * 3))
                )
        }
    }

    /// 数秒おきに流れる流れ星（夜のみ）。
    private func shootingStar(in size: CGSize) -> some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            let cycle = t.truncatingRemainder(dividingBy: 6) / 6
            let visible = cycle < 0.16
            let streak = visible ? cycle / 0.16 : 0
            Capsule()
                .fill(Color.white.opacity(visible ? (1 - streak) * 0.9 : 0))
                .frame(width: 16, height: 1.5)
                .rotationEffect(.degrees(26))
                .position(
                    x: size.width * (0.14 + 0.5 * streak),
                    y: size.height * (0.1 + 0.3 * streak)
                )
        }
    }

    private func hills(in size: CGSize) -> some View {
        ZStack {
            HillShape(crest: 0.42, peakX: 0.3)
                .fill(hillColors.0)
            HillShape(crest: 0.3, peakX: 0.75)
                .fill(hillColors.1)
        }
        .frame(width: size.width, height: size.height)
    }

    private var hillColors: (Color, Color) {
        switch phase {
        case .dawn: return (Color(hex: "#A08E52"), Color(hex: "#C0A868"))
        case .day: return (Color(hex: "#5B9550"), Color(hex: "#7CB56B"))
        case .dusk: return (Color(hex: "#5A4F3E"), Color(hex: "#7A6B52"))
        case .night: return (Color(hex: "#1E2440"), Color(hex: "#2A3050"))
        }
    }

    private func stars(in size: CGSize) -> some View {
        let points: [(Double, Double)] = [
            (0.12, 0.22), (0.3, 0.45), (0.48, 0.15), (0.58, 0.38), (0.9, 0.55), (0.34, 0.12),
        ]
        return ForEach(Array(points.enumerated()), id: \.offset) { i, point in
            Circle()
                .fill(Color.white.opacity(0.9))
                .frame(width: i.isMultiple(of: 2) ? 3 : 2)
                .position(x: size.width * point.0, y: size.height * point.1)
                .opacity(drift ? 1 : 0.2)
                .animation(
                    reduceMotion
                        ? nil
                        : .easeInOut(duration: 1.4).repeatForever(autoreverses: true).delay(Double(i) * 0.25),
                    value: drift
                )
        }
    }

    /// しとしと降り続ける雨。
    private func rain(in size: CGSize) -> some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            let fall = reduceMotion ? 0 : CGFloat((t * 26).truncatingRemainder(dividingBy: 22))
            Canvas { context, canvasSize in
                for i in 0..<14 {
                    let x = CGFloat(i) / 14 * canvasSize.width + 6 - fall * 0.35
                    let y = canvasSize.height * 0.3 + CGFloat(i % 3) * 10 + fall
                    var drop = Path()
                    drop.move(to: CGPoint(x: x, y: y))
                    drop.addLine(to: CGPoint(x: x - 4, y: y + 11))
                    context.stroke(
                        drop,
                        with: .color(Color(hex: "#5A87A8").opacity(0.7)),
                        style: StrokeStyle(lineWidth: 1.5, lineCap: .round)
                    )
                }
            }
        }
        .frame(width: size.width, height: size.height)
    }
}

/// もこもこの雲。
private struct CloudPuff: View {
    var scale: CGFloat = 1
    var color: Color = .white

    var body: some View {
        ZStack {
            Ellipse().frame(width: 46, height: 17)
            Circle().frame(width: 22).offset(x: -8, y: -8)
            Circle().frame(width: 15).offset(x: 9, y: -6)
        }
        .foregroundStyle(color)
        .scaleEffect(scale)
    }
}

/// 「︶︶」の形で羽ばたく鳥。flap（0〜1）で羽の上下が変わる。
private struct BirdShape: Shape {
    var flap: Double

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let midY = rect.midY
        let wingY = midY - rect.height * 0.9 * flap
        path.move(to: CGPoint(x: rect.minX, y: midY))
        path.addQuadCurve(
            to: CGPoint(x: rect.midX, y: midY),
            control: CGPoint(x: rect.width * 0.25, y: wingY)
        )
        path.addQuadCurve(
            to: CGPoint(x: rect.maxX, y: midY),
            control: CGPoint(x: rect.width * 0.75, y: wingY)
        )
        return path
    }
}

/// なだらかな丘。
private struct HillShape: Shape {
    var crest: CGFloat
    var peakX: CGFloat

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let baseY = rect.maxY
        let peakY = rect.maxY - rect.height * crest
        path.move(to: CGPoint(x: rect.minX, y: baseY))
        path.addLine(to: CGPoint(x: rect.minX, y: baseY - rect.height * crest * 0.35))
        path.addQuadCurve(
            to: CGPoint(x: rect.width * peakX, y: peakY),
            control: CGPoint(x: rect.width * peakX * 0.45, y: peakY)
        )
        path.addQuadCurve(
            to: CGPoint(x: rect.maxX, y: baseY - rect.height * crest * 0.2),
            control: CGPoint(x: rect.width * (peakX + (1 - peakX) * 0.55), y: peakY + rect.height * 0.08)
        )
        path.addLine(to: CGPoint(x: rect.maxX, y: baseY))
        path.closeSubpath()
        return path
    }
}

// MARK: - マスキングテープ貼り

/// 挿絵を日記帳に貼り込む枠。少し傾き、上両隅に半透明のマスキングテープが付く。
/// 表示された瞬間、少し大きめの位置から「ぺたっ」と貼り付くモーションが入る。
struct TapedPicture<Content: View>: View {
    var rotation: Double = -1.5
    var tapeColor: Color = Color.appTeal

    @ViewBuilder var content: Content

    @State private var pasted = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        content
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(alignment: .topLeading) {
                tape.rotationEffect(.degrees(-38)).offset(x: -12, y: -4)
            }
            .overlay(alignment: .topTrailing) {
                tape.rotationEffect(.degrees(36)).offset(x: 12, y: -4)
            }
            .rotationEffect(.degrees(pasted || reduceMotion ? rotation : rotation - 4))
            .scaleEffect(pasted || reduceMotion ? 1 : 1.07)
            .opacity(pasted || reduceMotion ? 1 : 0)
            .appShadow(.soft)
            .onAppear {
                withAnimation(.spring(response: 0.5, dampingFraction: 0.6).delay(0.15)) {
                    pasted = true
                }
            }
    }

    private var tape: some View {
        Rectangle()
            .fill(tapeColor.opacity(0.5))
            .frame(width: 44, height: 13)
    }
}

// MARK: - 誓約印（WG-01のみで使用。2026-07-30：SCR-03・04・05からは廃止した）

/// 「約束の時間」（`isProtectedTime`）を表す朱の角印「誓」。
/// 2026-07-30：ホーム画面型体の各画面（SCR-03・04・05）からは廃止し、ホーム画面ウィジェット
/// （WG-01。`TodayScheduleWidget.swift`）専用の部品となった（ウィジェットには`RecordStatusControl`が
/// 無く、他に「約束の時間」を示す手段がないため残置）。表示文言は「誓いの時間」→「約束の時間」に
/// 統一したが、印字そのもの（「誓」の1文字）は変更していない。
struct OathMark: View {
    var body: some View {
        Text("誓")
            .font(.system(.caption2, design: .serif).weight(.bold))
            .foregroundStyle(Color.appLeafText)
            .padding(.horizontal, 3)
            .padding(.vertical, 2)
            .overlay(
                Rectangle()
                    .stroke(Color.appLeafText.opacity(0.8), lineWidth: 1)
            )
            .accessibilityLabel("約束の時間")
    }
}

#Preview("空の絵：時間帯") {
    VStack(spacing: 24) {
        TapedPicture(tapeColor: .appDawn) { SkyScene(phase: .dawn).frame(height: 96) }
        TapedPicture(rotation: 1.2, tapeColor: .appDay) { SkyScene(phase: .day).frame(height: 96) }
        TapedPicture(tapeColor: .appDusk) { SkyScene(phase: .dusk).frame(height: 96) }
        TapedPicture(rotation: 1.2, tapeColor: .appNight) { SkyScene(phase: .night).frame(height: 96) }
    }
    .padding(24)
    .background(Color.appPaper)
}

#Preview("空の絵：天気") {
    VStack(spacing: 24) {
        TapedPicture(tapeColor: .appTeal) { SkyScene(phase: .day, weather: .cloudy).frame(height: 96) }
        TapedPicture(rotation: 1.4, tapeColor: .appNight) { SkyScene(phase: .day, weather: .rainy).frame(height: 96) }
    }
    .padding(24)
    .background(Color.appPaper)
}
