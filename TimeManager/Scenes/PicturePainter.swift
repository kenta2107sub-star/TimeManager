import Foundation

/// ホームの絵の種類（FR-33）。並びは月曜から
enum HomePicture: Int, CaseIterable, Identifiable {
    case rail, cat, tank, marble, tower, balloon, season

    /// 設定で選んだ絵を、この端末に残すときの名前。値は`rawValue`か`changesDaily`
    static let storageKey = "homePicture"
    static let changesDaily = -1

    var id: Int { rawValue }
    var name: String { ["列車", "猫", "水そう", "玉ころがし", "塔", "気球", "季節"][rawValue] }
    /// 約束を全部やった日数で姿が変わるか
    var countsDays: Bool { self == .tower || self == .balloon }
}

/// 絵の中の約束1つ。時刻は0:00からの分
struct PicturePromise: Equatable {
    /// 猫がまねをすること
    enum Mimic: String { case exercise, reading, study, brushing, none }
    enum State { case yet, waiting, doing, done }

    var start: Double
    var length: Double
    var mimic = Mimic.none
    /// 始めた時刻と終えた時刻。まだなら無限大
    var begun = Double.infinity
    var ended = Double.infinity

    var late: Double { begun == .infinity ? 0 : max(0, begun - start) }

    func state(at t: Double) -> State {
        if t >= begun { return t < ended ? .doing : .done }
        return t < start ? .yet : .waiting
    }
}

/// 絵に渡す値。これだけで、同じ絵が決まる
struct PictureInput: Equatable {
    /// 絵の中の時刻（0:00からの分）
    var t: Double
    /// 猫の部屋の時計に出す時刻。始めた直後は絵の中だけ時間を進めるので、分けて持つ。`nil`なら`t`と同じ
    var wallTime: Double?
    /// 始まりの早い順
    var promises: [PicturePromise] = []
    /// 塔の階と、気球の旅の日数。1から
    var days = 1
    /// 0から冬・春・夏・秋
    var season = 0
    /// 季節の絵で、隠れている動物を見つけたか
    var isFound = false
    /// 動きに使う秒数
    var seconds = 0.0
    /// 動かさないとき
    var isStill = false
    /// 前の日の絵か。もう始められないので、待たせた分数の札を出さない
    var isPast = false
    /// 絵を押してからの秒数
    var tapAge = 99.0
    /// 水そうにえさを入れた場所と、入れてからの秒数
    var food: Food?

    struct Food: Equatable {
        var x: Double
        var y: Double
        var age: Double
    }
}

/// 見本（scenes.js）と同じ計算で、図形を並べる。7つの絵で共通の部分
struct PicturePainter {
    struct Station {
        let index: Int
        let x: Double
        let promise: PicturePromise
        let state: PicturePromise.State

        /// 始めたか
        var isIn: Bool { state == .doing || state == .done }
        var start: Double { promise.start }
        var begun: Double { promise.begun }
        var ended: Double { promise.ended }
        var late: Double { promise.late }
    }

    let input: PictureInput
    let stations: [Station]
    /// 夜の深さ。0〜1
    let night: Double
    let skyTop: PictureColor
    let skyLow: PictureColor

    var t: Double { input.t }
    var days: Int { input.days }

    init(_ input: PictureInput) {
        self.input = input
        let count = input.promises.count
        stations = input.promises.enumerated().map { index, promise in
            Station(index: index, x: count > 1 ? 58 + 226 * Double(index) / Double(count - 1) : 170, promise: promise, state: promise.state(at: input.t))
        }
        let keys: [(t: Double, top: PictureColor, low: PictureColor, night: Double)] = [
            (285, "#0f1636", "#2b3873", 1), (330, "#5b3f86", "#ee8a6b", 0.55), (360, "#f7a8a0", "#ffe3b0", 0.12), (425, "#fbcfae", "#fff0c9", 0.03), (470, "#8fd0f0", "#e9f7ef", 0), (1000, "#79c3ee", "#e2f4f6", 0),
            (1040, "#f3b184", "#ffe3ae", 0.05), (1080, "#e9744f", "#ffc685", 0.2), (1125, "#5b3f86", "#ee8a6b", 0.55), (1200, "#19224f", "#4b4f92", 0.85),
            (1435, "#0f1636", "#2b3873", 1)
        ]
        var i = 0
        while i < keys.count - 2, input.t > keys[i + 1].t { i += 1 }
        let a = keys[i], b = keys[i + 1], k = min(1, max(0, (input.t - a.t) / (b.t - a.t)))
        skyTop = a.top.mixed(with: b.top, k)
        skyLow = a.low.mixed(with: b.low, k)
        night = a.night + (b.night - a.night) * k
    }

    func draw(_ picture: HomePicture) -> [PictureNode] {
        switch picture {
        case .rail: return rail().nodes
        case .cat: return cat().nodes
        case .tank: return tank().nodes
        case .marble: return marble().nodes
        case .tower: return tower().nodes
        case .balloon: return balloon().nodes
        case .season: return season().nodes
        }
    }

    // MARK: - 約束の様子

    /// 飛ばした約束がなく、全部終えたか。休むのもお祝いも、このときだけ
    var isAllDone: Bool { !stations.isEmpty && stations.allSatisfy { $0.state == .done } }
    /// 休んでいるか。約束がない日は23:30に休む
    var isResting: Bool { stations.isEmpty ? t >= 1410 : isAllDone }
    /// 時刻を過ぎたのに、始めていない約束
    var waiting: Station? { stations.first { $0.state == .waiting } }
    func minutesWaited(_ station: Station) -> Int { Int((t - station.start).rounded(.down)) }
    /// 待たせた長さの3段階
    func level(_ station: Station) -> Int { minutesWaited(station) < 5 ? 0 : minutesWaited(station) < 15 ? 1 : 2 }
    /// 全部のうち、最後に終えてからの分数。全部終えたときだけ使う
    var minutesSinceDone: Double { stations.map(\.ended).max().map { t - $0 } ?? 99 }
    /// 全部を、遅れなしで終えた
    var isPerfect: Bool { isAllDone && stations.allSatisfy { $0.late == 0 } }
    /// 札に出す、待たせている約束
    var waitingToTell: Station? { input.isPast ? nil : waiting }
    /// 押した直後に1から0へ減る
    func poke(_ length: Double) -> Double { input.tapAge < length ? 1 - input.tapAge / length : 0 }

    // MARK: - 動きと色

    var seconds: Double { input.isStill ? 0 : input.seconds }
    func wave(_ speed: Double, _ phase: Double = 0) -> Double { input.isStill ? 0 : sin(input.seconds * speed + phase) }
    func wave(_ speed: Double, _ phase: Int) -> Double { wave(speed, Double(phase)) }

    /// 夜は青い光を掛ける
    func nt(_ color: PictureColor, _ k: Double = 1) -> PictureColor {
        color.lit(by: PictureColor(stringLiteral: "#ffffff").mixed(with: "#6473c4", min(1, night * k)))
    }

    func f1(_ value: Double) -> Double { PictureLayer.f1(value) }

    // MARK: - 共通の絵

    func zzz(_ o: inout PictureLayer, _ x: Double, _ y: Double) {
        for i in 0..<3 {
            let d = Double(i)
            o.txt(x + d * 8, y - d * 10 + wave(1.5, d) * 1.5, "z", "#fff", size: 11 + d * 1.5, op: 0.95 - d * 0.22)
        }
    }

    /// 守れた直後だけのごほうび
    func party(_ o: inout PictureLayer, _ x: Double, _ y: Double) {
        let k = minutesSinceDone / 9
        guard isAllDone, k >= 0, k < 1 else { return }
        let colors: [PictureColor] = ["#ffd23f", "#ff7a6b", "#59d98c", "#6fb6e8", "#fff"]
        for i in 0..<26 {
            let a = Double(i) * 2.4, r = (18 + Double(i % 5) * 9) * min(1, k * 2.4)
            let px = x + cos(a) * r, py = y + sin(a) * r * 0.75 + k * k * 34
            o.rec(px - 1.5, py, 3, 4.6, colors[i % 5], 1, op: 1 - k, .rotate(Double(i) * 40 + k * 300, f1(px), f1(py)))
        }
    }

    /// 全部を約束どおりに終えた夜は、星が流れる
    func shooting(_ o: inout PictureLayer) {
        guard isPerfect, !input.isStill else { return }
        let k = (seconds * 0.22).truncatingRemainder(dividingBy: 1)
        guard k <= 0.3 else { return }
        let q = k / 0.3, x = 330 - q * 90, y = 8 + q * 34
        o.ln("M\(f1(x)) \(f1(y))l22 -8.5", "#fff6d0", 1.8, op: 1 - q)
        o.star5(x, y, 3.4, "#fff6d0", op: 1 - q * 0.5)
    }

    func heaven(_ o: inout PictureLayer) {
        // 月は、0時を過ぎても明け方まで残る
        let d = (t - 360) / 780, m = ((t < 330 ? t + 1440 : t) - 1080) / 355
        o.rec(0, 0, 350, 130, paint: .vertical(skyTop, skyLow))
        if night > 0.35 {
            for i in 0..<34 {
                let x = Double((i * 61 + 17) % 346), y = Double((i * 37 + 9) % 66 + 3), r = 0.5 + Double(i % 4) * 0.32
                o.cir(x, y, r, "#fff8dc", op: (night - 0.35) * 1.6 * (0.6 + 0.4 * wave(1.5, i)))
            }
        }
        if d > -0.06, d < 1.03 {
            let x = 24 + d * 302, y = 88 - sin(max(0, d) * .pi) * 62
            o.glow(x, y, 46, 0.75)
            o.cir(x, y, 12.5, d > 0.88 || d < 0.06 ? "#ff9f5a" : "#ffd84f")
        }
        if m > 0.05 {
            let x = 258 + m * 34, y = 58 - m * 22
            o.glow(x, y, 32, 0.4)
            o.cir(x, y, 11.5, "#fbf0c4")
            o.cir(x - 3, y - 2, 2, "#eadba0")
            o.cir(x + 4, y + 3, 1.5, "#eadba0")
            o.cir(x + 2, y - 5, 1.1, "#eadba0")
        }
    }

    func cloud(_ o: inout PictureLayer, _ x: Double, _ y: Double, _ k: Double, _ opacity: Double) {
        let shade = nt("#d9e6ee", 0.9), white = nt("#fff", 0.8)
        o.group([.move(f1(x), y), .scale(k, k)]) {
            $0.group(op: opacity) {
                $0.cir(1, 2, 7.5, shade)
                $0.cir(21, 2.5, 7.5, shade)
                $0.rec(-5, 1, 32, 9, shade, 4.5)
                $0.cir(0, 0, 7.5, white)
                $0.cir(10, -4, 10, white)
                $0.cir(21, 0, 8, white)
                $0.rec(-4, -1, 31, 8, white, 4)
            }
        }
    }

    func clouds(_ o: inout PictureLayer) {
        for (i, c) in [(62.0, 48.0, 0.95), (286, 26, 0.8), (178, 52, 0.62)].enumerated() {
            let x = (c.0 + seconds * (1.2 + Double(i) * 0.5)).truncatingRemainder(dividingBy: 410) - 34
            cloud(&o, x, c.1, c.2, 0.95 - night * 0.5)
        }
    }

    func bird(_ o: inout PictureLayer, _ x: Double, _ y: Double, _ k: Double = 1) {
        let tip = f1(y - 2 * k - wave(8) * 1.5), top = f1(y - 3 * k)
        o.ln("M\(f1(x - 5 * k)) \(tip)Q\(f1(x - 2 * k)) \(top) \(f1(x)) \(f1(y))Q\(f1(x + 2 * k)) \(top) \(f1(x + 5 * k)) \(tip)", nt("#3b4a58"), 1.3)
    }
}
