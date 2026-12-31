import Foundation

extension PicturePainter {
    /// 金：毎日1階ずつ建つ塔。今日の分は、約束を守るごとに壁・窓・花・屋根の順でできていく
    func tower() -> PictureLayer {
        let isOff = isResting, w = waiting, lv = w.map(level) ?? 0, isHigh = days >= 20, isMiddle = days >= 7, hot = poke(2)
        var o = PictureLayer()
        heaven(&o)
        shooting(&o)
        townBelow(&o, isHigh: isHigh, isMiddle: isMiddle)

        let X = 232.0, W = 74.0, F = 25.0, below = max(0, min(2, days - 1)), base = isMiddle || isHigh ? 131.0 : 117
        let top = base - F * Double(below + 1), isLit = night > 0.3 && !isOff
        var parts = 0, active: Station?
        for p in stations where p.isIn {
            if t - p.begun > 8 { parts = max(1, Int((4 * Double(p.index + 1) / Double(stations.count) + 0.5).rounded(.down))) } else { active = p }
        }
        for f in 0..<below { floor(&o, base - F * Double(f + 1), f + days, parts: 3, hasFolk: true, isLit: isLit, isOff: isOff) }
        floor(&o, top, below + days, parts: parts, hasFolk: false, isLit: isLit, isOff: isOff)
        crane(&o, isLit: isLit)

        let load = w ?? active
        if load != nil || stations.contains(where: { $0.state == .yet }) {
            let k = active.map { min(1, (t - $0.begun) / 8) } ?? 0, e = k * k * (3 - 2 * k)
            let sway = (w != nil ? wave(2.2) * [6, 9, 12][lv] : wave(0.8) * 2.5) * (1 - k)
            let cx = 144 + (X + W / 2 - 144) * e, cy = 72 + (top + 6 - 72) * k * k
            o.rec(cx - 5, 50, 10, 4, nt("#6b7684", 0.6), 1.5)
            o.ln("M\(f1(cx)) 53L\(f1(cx + sway)) \(f1(cy - 8))", nt("#5b6570", 0.5), 1.4)
            o.group([.move(f1(cx + sway), f1(cy)), .rotate(f1(-sway * 0.7), 0, 0)]) {
                $0.ln("M-15 0L0 -8L15 0", nt("#5b6570", 0.5), 1.4)
                piece(&$0, min(3, parts), wall: (below + days) % 3)
            }
        }
        if !isOff { builder(&o, at: isMiddle || isHigh ? 122 : base - 5, hasStage: isMiddle || isHigh, w: w, lv: lv, hot: hot) }

        let goals = [(7, "街を見下ろす"), (20, "雲の上"), (40, "星に届く")]
        let sign = goals.first { $0.0 > days }.map { "\(days)階　\($0.1)まで あと\($0.0 - days)階" } ?? "\(days)階　星に届きました"
        o.label(0, 108, sign, "#206045")
        if let w = waitingToTell {
            let minutes = minutesWaited(w)
            o.label(194, 70, minutes < 1 ? "合図をどうぞ" : "\(["合図まち", "お茶で一服", "うとうと"][lv]) \(minutes)分")
        }
        if isOff, minutesSinceDone < 40, isPerfect { fireworks(&o) }
        if isOff { zzz(&o, X + W - 6, top - 12) }
        party(&o, X + W / 2, top)
        return o
    }

    private func townBelow(_ o: inout PictureLayer, isHigh: Bool, isMiddle: Bool) {
        if isHigh {
            clouds(&o)
            o.group([.move(f1((seconds * 11).truncatingRemainder(dividingBy: 430) - 40), 54)]) {
                $0.pa("M0 2q14 -5 28 0q5 2 7 4H4z", nt("#fff", 0.6))
                $0.pa("M11 3l-6 9h5l10 -9z", nt("#c9d5dd", 0.7))
                $0.pa("M2 2l-4 -7h5l5 7z", nt("#e0533f", 0.6))
                $0.ln("M-4 4h-26", "#fff", 2, op: 0.5)
            }
            for (i, c) in [(10.0, 118.0, 2.4), (84, 122, 2.2), (168, 120, 2.3), (330, 116, 2.4)].enumerated() {
                cloud(&o, c.0 + wave(0.25, i) * 5 - 18, c.1, c.2, 1)
            }
            return
        }
        clouds(&o)
        let d = isMiddle ? 34.0 : 0, building = nt("#a9bdd0").mixed(with: skyLow, 0.35)
        for (i, b) in [(0.0, 62.0, 24.0), (20, 80, 22), (40, 54, 20), (58, 72, 26), (152, 68, 22), (172, 82, 22), (318, 62, 34)].enumerated() {
            let (x, y, a) = b
            o.rec(x, y + d, a, 90, building)
            o.rec(x, y + d, a * 0.3, 90, "#fff", 0, op: 0.14)
            if night > 0.3 {
                for z in 0..<6 where (z * 5 + i * 3) % 7 < 4 {
                    o.rec(x + 4 + Double(z % 2) * 9, y + d + 7 + Double(z >> 1) * 11, 4.5, 5.5, "#ffdf8a", 0.6, op: 0.9)
                }
            }
        }
        if !isMiddle {
            o.pa("M0 112Q90 104 180 111T350 108V130H0Z", nt("#8fbf82"))
            for (x, y) in [(104.0, 112.0), (138, 114), (336, 112)] {
                o.rec(x - 1.4, y - 7, 2.8, 8, nt("#7b5b3e"))
                o.cir(x, y - 11, 7, nt("#4f9a5e"))
            }
        }
    }

    /// 1階分。`parts`は、壁・窓・花・屋根のうち、できた数
    private func floor(_ o: inout PictureLayer, _ y: Double, _ f: Int, parts: Int, hasFolk: Bool, isLit: Bool, isOff: Bool) {
        let X = 232.0, W = 74.0, F = 25.0, walls: [PictureColor] = ["#f7e3c4", "#f4d3cb", "#d9e8dc"], folk: [PictureColor] = ["#d8574a", "#3f86c4", "#7a62c9"]
        if parts >= 1 {
            o.rec(X, y + 3, W, F - 3, nt(walls[f % 3]))
            o.rec(X + W - 13, y + 3, 13, F - 3, "#000", 0, op: 0.1)
            o.rec(X - 4, y + F - 3.4, W + 8, 3.8, nt("#b07d4c"), 1)
        }
        if parts >= 2 {
            for (j, d) in [7.0, 30, 53].enumerated() {
                if isLit { o.glow(X + d + 7, y + 12, 15, 0.55) }
                o.rec(X + d - 1, y + 6, 16, 12.5, nt("#fff", 0.6), 1.5)
                o.rec(X + d, y + 7, 14, 10.5, isLit ? "#ffd970" : isOff ? nt("#54648f", 0.3) : nt("#8fcbe6"), 1)
                if hasFolk, !isOff, (f + j) % 3 != 0 {
                    let sway = wave(0.9, f + j) * 2.4
                    o.cir(X + d + 7 + sway, y + 13, 2.6, nt("#7a5236", 0.4))
                    o.rec(X + d + 4 + sway, y + 15, 6, 3, nt(folk[(f + j) % 3], 0.4), 1)
                }
                o.rec(X + d + 6.4, y + 7, 1.2, 10.5, nt("#fff", 0.6))
            }
        }
        if parts >= 3 {
            let flowers: [PictureColor] = ["#f0708a", "#59b86c", "#ffd04a", "#59b86c", "#f0708a"]
            for d in [7.0, 30, 53] {
                o.rec(X + d - 2, y + 18.4, 18, 3.6, nt("#8a5d3b"), 1)
                for (j, color) in flowers.enumerated() { o.cir(X + d + Double(j) * 3.5, y + 17.6 - Double(j % 2), 2.2, nt(color)) }
            }
        }
        if parts >= 4 {
            o.pa("M\(X - 9) \(y + 4)L\(X + 5) \(y - 8)H\(X + W - 5)L\(X + W + 9) \(y + 4)Z", nt("#3f86c4"))
            o.pa("M\(X + W - 22) \(y - 8)H\(X + W - 5)L\(X + W + 9) \(y + 4)H\(X + W - 10)Z", "#000", op: 0.12)
            o.rec(X - 9, y + 2.4, W + 18, 2.4, nt("#2b6699"), 1)
        }
    }

    private func crane(_ o: inout PictureLayer, isLit: Bool) {
        let yellow = nt("#f2b632", 0.6), dark = nt("#b9831a", 0.6)
        o.rec(112, 48, 7, 90, yellow, 1)
        for i in 0..<6 { o.ln("M113 \(54 + i * 13)l5 13M118 \(54 + i * 13)l-5 13", dark, 1.2) }
        o.rec(76, 46, 236, 5, yellow, 1)
        for i in 0..<12 { o.ln("M\(124 + i * 15) 51l7.5 -5l7.5 5", dark, 1.1) }
        o.ln("M115.5 37L80 47M115.5 37L262 47", dark, 1.2)
        o.rec(113, 36, 5, 12, yellow, 1)
        o.rec(77, 51, 18, 10, nt("#6b7684", 0.6), 1.5)
        o.rec(119, 52, 14, 14, nt("#e0533f", 0.6), 2)
        o.rec(122, 54.5, 8, 6.5, isLit ? "#ffe08a" : nt("#dff2fa"), 1)
    }

    /// クレーンがつり上げる、次の部分
    private func piece(_ o: inout PictureLayer, _ kind: Int, wall: Int) {
        let walls: [PictureColor] = ["#f7e3c4", "#f4d3cb", "#d9e8dc"]
        switch kind {
        case 0:
            o.rec(-19, 0, 38, 14, nt(walls[wall]), 1.5)
            o.rec(-19, 11, 38, 3, nt("#b07d4c"))
        case 1:
            for d in [-17.0, 1] {
                o.rec(d, 0, 16, 13, nt("#fff", 0.6), 1.5)
                o.rec(d + 1.5, 1.5, 13, 10, nt("#8fcbe6"), 1)
            }
        case 2:
            o.rec(-18, 5, 36, 6, nt("#8a5d3b"), 1.5)
            let flowers: [PictureColor] = ["#f0708a", "#59b86c", "#ffd04a", "#59b86c", "#f0708a", "#59b86c", "#ffd04a"]
            for (j, color) in flowers.enumerated() { o.cir(-14 + Double(j) * 4.7, 4 - Double(j % 2) * 1.4, 3.2, nt(color)) }
        default:
            o.pa("M-24 12L-13 0H13L24 12Z", nt("#3f86c4"))
        }
    }

    private func builder(_ o: inout PictureLayer, at y: Double, hasStage: Bool, w: Station?, lv: Int, hot: Double) {
        if hasStage {
            o.rec(172, 122, 60, 4, nt("#b07d4c"), 1)
            o.ln("M178 126l-6 10M226 126l6 10", nt("#8a5d3b"), 2)
        }
        let isDrowsy = w != nil && lv == 2, bob = w != nil ? 0 : abs(wave(4)) * 2, orange = nt("#ee8a34", 0.5)
        o.group([.move(208, f1(y - bob)), .scale(1.35, 1.35)]) {
            $0.ell(0, 0.2, 6, 1.4, "#000", op: 0.16)
            $0.rec(-4.4, -9, 8.8, 9, orange, 3)
            $0.rec(-4.4, -6, 8.8, 1.8, "#fff36b", 0, op: 0.9)
            $0.cir(0, -13, 5, nt("#f6d0a8", 0.4))
            $0.pa("M-6 -13.6a6 6 0 0 1 12 0h2v1.8h-14.6v-1.8z", nt("#ffd23f", 0.3))
            if isDrowsy {
                $0.ln("M-3 -11.6q1.2 1 2.4 0M1 -11.6q1.2 1 2.4 0", "#2b1a10", 0.9)
            } else {
                $0.cir(-1.8, -11.8, 0.9, "#2b1a10")
                $0.cir(2, -11.8, 0.9, "#2b1a10")
            }
            if w != nil {
                $0.rec(4.4, -8, 4.6, 4.4, "#fff", 1)
                $0.ln("M6.7 -9.4q1.6 -2 0 -4", "#fff", 1, op: 0.8)
            } else {
                $0.ln("M4 -7l5 \(f1(-5 + wave(hot != 0 ? 14 : 4) * 3))M-4 -7l-4 \(f1(3 - hot * 9))", orange, 2.6)
            }
        }
        if isDrowsy { o.txt(220, 98 + wave(2), "z", "#fff") }
    }

    private func fireworks(_ o: inout PictureLayer) {
        let bursts: [(Double, Double, PictureColor, Double)] = [(70, 60, "#ffd23f", 0), (150, 74, "#ff8fa8", 1.1), (330, 56, "#7fe0ff", 2)]
        for (x, y, color, phase) in bursts {
            let k = input.isStill ? 0.5 : (seconds * 0.55 + phase).truncatingRemainder(dividingBy: 1)
            for i in 0..<12 {
                let a = Double(i) * .pi / 6
                o.cir(x + cos(a) * 20 * k, y + sin(a) * 20 * k + k * k * 6, 1.8, color, op: 1 - k)
            }
        }
    }
}
