import Foundation

extension PicturePainter {
    /// 水：ふぐの水そう。約束を始めると魚が1匹ずつ出てくる。待たせると、ふぐがふくらむ
    func tank() -> PictureLayer {
        let w = waiting, isOff = isResting, T = seconds, deep = isOff ? 1 : night * 0.8
        func q(_ color: PictureColor, _ k: Double = 1) -> PictureColor {
            color.lit(by: PictureColor(stringLiteral: "#ffffff").mixed(with: "#4660b8", min(1, deep * k)))
        }
        func mix(_ a: PictureColor, _ b: PictureColor) -> PictureColor { a.mixed(with: b, deep) }
        var o = PictureLayer()
        o.rec(0, 0, 350, 130, paint: .vertical(mix("#8fe3ee", "#17397a"), mix("#2384bd", "#0a1c4a")))
        let surface = (0..<12).map { i -> String in
            "Q\(350 - i * 30 - 15) \(f1(5 + (i % 2 == 1 ? 4 : -2) + wave(1.4, i) * 1.5)) \(350 - i * 30 - 30) 5"
        }.joined()
        o.pa("M0 0H350V5\(surface)Z", "#fff", op: 0.35 - deep * 0.2)
        if deep < 0.7 {
            for (i, x) in [24.0, 96, 250, 312].enumerated() { o.pa("M\(f1(x + wave(0.4, i) * 9)) 0h30l-40 130h-46z", "#fff", op: 0.13 * (1 - deep)) }
        }
        for (i, fish) in [(70.0, 40.0), (84, 46), (97, 38), (110, 47), (122, 41)].enumerated() {
            let a = (fish.0 + T * 7).truncatingRemainder(dividingBy: 400) - 25, b = fish.1 + 28 + wave(1.2, i) * 3
            o.group([.move(f1(a), f1(b))]) {
                $0.ell(0, 0, 4, 1.8, q("#bfe9f5"))
                $0.pa("M-3 0l-4 -2.4v4.8z", q("#bfe9f5"))
            }
        }
        reef(&o, q: { q($0) })

        // 全部始めると宝箱が開く
        let hasAll = !stations.isEmpty && stations.allSatisfy(\.isIn), lid = hasAll ? min(1, (t - (stations.last?.begun ?? 0)) / 8) : 0
        if lid != 0 { o.glow(158, 104, 30 * lid, lid) }
        o.rec(145, 107, 26, 13, q("#9a5f33"), 1.5)
        o.rec(145, 111, 26, 2.4, q("#e0b13c"))
        o.rec(155.5, 109, 5, 6, q("#e0b13c"), 1)
        if lid != 0 { for a in [148.0, 154, 160, 166] { o.cir(a, 106, 3, "#ffd84f") } }
        o.group([.rotate(f1(-62 * lid), 145, 107)]) {
            $0.pa("M145 107Q145 98 158 98Q171 98 171 107Z", q("#b5733f"))
            $0.rec(155.5, 98.5, 5, 8.5, q("#e0b13c"))
        }
        o.star5(76, 119, 6, q("#ff9f5a"))
        for i in 0..<12 {
            let k = (T * 0.13 + Double(i) / 12).truncatingRemainder(dividingBy: 1)
            o.ring([120, 292, 60][i % 3] + wave(2, i) * 4, 116 - k * 112, 1.2 + Double(i % 3) * 1.1, "#fff", 0.9, op: 0.7 * (1 - k * 0.4))
        }

        school(&o, isOff: isOff, q: q)
        puffer(&o, w: w, isOff: isOff)

        if isOff {
            for (i, jelly) in [(60.0, 50.0), (112, 66), (168, 54), (226, 74)].enumerated() {
                let a = jelly.0, y = jelly.1 + wave(0.7, i) * 7
                o.cir(a, y, 24, paint: .jellyGlow, op: 0.8)
                o.pa("M\(a - 11) \(f1(y))Q\(a - 11) \(f1(y - 14)) \(a) \(f1(y - 14))Q\(a + 11) \(f1(y - 14)) \(a + 11) \(f1(y))"
                    + "Q\(a + 5) \(f1(y + 3)) \(a) \(f1(y))Q\(a - 5) \(f1(y + 3)) \(a - 11) \(f1(y))Z", "#e4f6ff", op: 0.85)
                for leg in [-7, -2.5, 2.5, 7] { o.ln("M\(a + leg) \(f1(y + 1))q\(f1(wave(1.4, leg) * 4)) 8 0 15", "#e4f6ff", 1.3, op: 0.7) }
            }
        }
        if let w = waitingToTell {
            let minutes = minutesWaited(w)
            o.label(118, 40, minutes < 1 ? "そろそろかな" : "\(["ぷく", "ぷくー", "ぷっくー！"][level(w)]) \(minutes)分")
        }
        o.pa("M0 130V96Q8 104 10 130ZM340 130Q344 104 350 92V130Z", q("#1f6f4a"), op: 0.75)
        party(&o, 158, 70)
        return o
    }

    private func reef(_ o: inout PictureLayer, q: (PictureColor) -> PictureColor) {
        o.pa("M0 104Q80 92 160 102T350 98V130H0Z", q("#4a9aa8"), op: 0.5)
        o.pa("M0 115Q60 105 130 113T260 110T350 115V130H0Z", q("#f3dfaa"))
        o.ln("M20 122q14 -4 28 0M90 120q14 -4 28 0M176 123q14 -4 28 0M232 119q10 -3 20 0", q("#dcc284"), 1.6)
        o.pa("M256 117Q250 82 282 78Q296 60 320 74Q350 82 346 117Z", q("#8d93a8"))
        o.pa("M262 117Q258 88 284 82Q296 68 312 74Q288 84 284 117Z", q("#a8aebf"))
        o.pa("M286 117Q283 94 302 93Q320 94 318 117Z", q("#3a4158"))
        let corals: [(Int, Int, PictureColor)] = [(268, 84, "#ff8a7a"), (334, 88, "#ffb347"), (322, 78, "#ff8a7a")]
        for (a, b, color) in corals { o.ln("M\(a) \(b)v-9M\(a) \(b - 4)l-5 -5M\(a) \(b - 4)l5 -6", q(color), 3.2) }
        let weeds: [(Double, Double, PictureColor)] = [(14, 60, "#2f9e5f"), (26, 42, "#46b974"), (38, 28, "#2f9e5f"), (206, 34, "#e2607a"),
                                                       (218, 24, "#f0859a"), (246, 30, "#46b974")]
        for (i, weed) in weeds.enumerated() {
            let (x, h, color) = weed, v = wave(1.1, i) * 7
            let d = "M\(x) 119Q\(f1(x - 8 + v / 2)) \(119 - h * 0.55) \(f1(x + v)) \(119 - h)"
            o.ln(d, q(color), 6.5)
            o.ln(d, "#fff", 1.2, op: 0.22)
        }
    }

    private func school(_ o: inout PictureLayer, isOff: Bool, q: (PictureColor, Double) -> PictureColor) {
        let T = seconds
        var pull = 0.0
        // 動かさないときは、えさを追う途中の姿で止まらないように、反応しない
        if let food = input.food, food.age < 4.5, !input.isStill { pull = min(1, (4.5 - food.age) * 0.8, food.age * 1.5) }
        if pull > 0, let food = input.food {
            for i in 0..<8 { o.cir(food.x + (Double(i) - 3.5) * 6, food.y + food.age * 8 + Double(i % 3) * 4, 1.9, "#ffcf6b", op: pull) }
        }
        let kinds: [(PictureColor, PictureColor)] = [("#ff7a3d", "#ffb27a"), ("#ffd23f", "#fff0a8"), ("#4f7ff0", "#9cc0ff"), ("#c66fe0", "#f0b8ff")]
        for p in stations where p.isIn {
            let i = Double(p.index), j = p.index % 4, k = min(1, (t - p.begun) / 10), speed = 0.2 + i * 0.045
            var x = 138 + sin(T * speed + i * 1.9) * 104, y = [58.0, 84, 46, 70][j] + sin(T * 0.7 + i) * 8
            var direction = cos(T * speed + i * 1.9) >= 0 ? 1.0 : -1
            if isOff {
                x = [54, 104, 190, 232][j]
                y = [106, 109, 108, 103][j] + wave(0.8, i)
                direction = 1
            }
            x = 302 + (x - 302) * k
            y = 106 + (y - 106) * k
            if pull > 0, !isOff, let food = input.food {
                let to = food.x + (i - 1.5) * 18
                direction = to > x ? 1 : -1
                x += (to - x) * pull * 0.8
                y += (food.y + 14 + i * 4 - y) * pull * 0.8
            }
            let body = q(kinds[j].0, 0.22), light = q(kinds[j].1, 0.22), f = wave(isOff ? 1 : 8, i) * 4
            o.group([.move(f1(x), f1(y)), .scale(direction * 1.35, 1.35)]) {
                $0.pa("M-9 0Q-13 -3 -18 \(f1(-7 + f))Q-15 0 -18 \(f1(7 + f))Q-13 3 -9 0Z", light)
                $0.pa(j == 1 ? "M-5 -6Q0 -16 7 -6Z" : "M-5 -6Q-1 -12 5 -6Z", light)
                $0.ell(0, 0, 11.5, 7.6, body)
                $0.ell(1, 3, 8.5, 3.6, light, op: 0.65)
                switch j {
                case 0:
                    $0.pa("M1 -7.6Q4 0 1 7.6H-2.4Q.6 0 -2.4 -7.6Z", "#fff")
                    $0.pa("M-6 -6.2Q-4.4 0 -6 6.2L-8.4 5Q-7.4 0 -8.4 -5Z", "#fff")
                case 2: $0.pa("M-9 -1.6Q0 -4 9 -1.4Q0 1 -9 -1.6Z", "#ffe08a")
                case 3:
                    $0.cir(-3, -2, 1.3, "#fff", op: 0.8)
                    $0.cir(0, 2, 1.1, "#fff", op: 0.8)
                    $0.cir(-6, 1, 1, "#fff", op: 0.8)
                default: break
                }
                $0.pa("M-1 2Q-6 \(f1(5 + f * 0.5)) -4 \(f1(8 + f * 0.5))Q1 7 2 3Z", light)
                if isOff {
                    $0.ln("M4.6 -1.6q2 1.8 4 0", "#16324f", 1.4)
                } else {
                    $0.cir(6.4, -1.6, 2.5, "#fff")
                    $0.cir(7, -1.6, 1.5, "#16324f")
                    $0.cir(7.5, -2.2, 0.5, "#fff")
                }
            }
            if k < 1 { o.glow(x, y, 22, 1 - k) }
        }
    }

    /// 待つほどふくらみ、始めると泡を出してしぼむ
    private func puffer(_ o: inout PictureLayer, w: Station?, isOff: Bool) {
        let just = stations.first { $0.state == .doing && t - $0.begun < 6 && $0.late > 0 }
        var big = 0.0
        if let w { big = min(1, 0.1 + Double(minutesWaited(w)) / 20) } else if let just { big = min(1, just.late / 20) * (1 - (t - just.begun) / 6) }
        let R = 10 + big * 21, py = poke(0.8), isCentered = w != nil || just != nil
        let fx = isCentered ? 196 : isOff ? 276 : 190 + wave(0.35) * 30, fy = isCentered ? 74 + wave(1.4) * 3 : isOff ? 58 : 66 + wave(0.9) * 8
        if let just {
            for i in 0..<9 { o.cir(fx + 20 + Double(i) * 6 * (t - just.begun) / 3, fy + wave(5, i) * 8, 2 + Double(i % 3), "#fff", op: 0.7) }
        }
        let sx = f1((1 + py * 0.12) * 10) / 10, sy = f1((1 - py * 0.1) * 10) / 10
        o.group([.move(f1(fx), f1(fy)), .scale(sx, sy)]) {
            if big > 0.08 {
                for i in 0..<18 {
                    let a = Double(i) / 18 * 6.283, tip = R + 3 + big * 4
                    $0.pa("M\(f1(cos(a - 0.07) * R)) \(f1(sin(a - 0.07) * R))L\(f1(cos(a) * tip)) \(f1(sin(a) * tip))"
                        + "L\(f1(cos(a + 0.07) * R)) \(f1(sin(a + 0.07) * R))Z", "#c2872a")
                }
            }
            $0.pa("M\(f1(R - 2)) 0q7 \(f1(-8 + wave(6) * 2)) 13 -6q-3 6 0 12q-6 2 -13 -6z", "#eab544")
            $0.pa("M\(f1(R * 0.2)) \(f1(R * 0.1))q\(f1(6 + wave(9) * 3)) -5 \(f1(9 + wave(9) * 3)) 3q-5 6 -9 1z", "#eab544")
            $0.cir(0, 0, R, "#f7ca57")
            $0.pa("M\(f1(-R * 0.95)) \(f1(R * 0.3))A\(f1(R)) \(f1(R)) 0 0 0 \(f1(R * 0.95)) \(f1(R * 0.3))"
                + "Q0 \(f1(R * 0.02)) \(f1(-R * 0.95)) \(f1(R * 0.3))Z", "#fff8e6")
            for (a, b) in [(-0.05, -0.66), (0.36, -0.52), (0.62, -0.18), (0.28, -0.2)] { $0.ell(a * R, b * R, R * 0.12, R * 0.09, "#c98f2e") }
            $0.ell(-R * 0.35, -R * 0.62, R * 0.26, R * 0.12, "#fff", op: 0.55)
            if isOff {
                $0.ln("M\(f1(-R * 0.72)) -1q2 2 4 0M\(f1(-R * 0.15)) -1q2 2 4 0", "#2b1a10", 1.5)
            } else {
                for a in [-0.56, 0.02] {
                    $0.cir(a * R, -R * 0.08, 3 + big * 3.4, "#fff")
                    $0.cir(a * R - 0.5, -R * 0.08, 1.8 + big * 2, "#2b1a10")
                    $0.cir(a * R + 0.4, -R * 0.08 - 1, 0.8 + big * 0.6, "#fff")
                }
                if let w, level(w) > 0 {
                    $0.ln("M\(f1(-R * 0.84)) \(f1(-R * 0.42))l\(f1(R * 0.34)) \(f1(R * 0.13))M\(f1(R * 0.28)) \(f1(-R * 0.42))l\(f1(-R * 0.34)) \(f1(R * 0.13))",
                          "#2b1a10", 2.2)
                }
            }
            $0.cir(-R * 0.82, R * 0.16, 1.6 + big * 2, "#ff9f8a", op: 0.75)
            $0.cir(R * 0.3, R * 0.16, 1.6 + big * 2, "#ff9f8a", op: 0.75)
            $0.ell(-R * 0.28, R * 0.26, 1.8 + big * 1.6, 1.4 + big * 2, "#b9444f")
        }
    }
}
