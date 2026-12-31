import Foundation

extension PicturePainter {
    /// 日：季節の見つけもの。隠れている動物を押すと、出てくる
    func season() -> PictureLayer {
        let S = input.season, isOff = isResting
        let looks: [(near: PictureColor, middle: PictureColor, far: PictureColor, animal: String)] = [
            ("#f5fafc", "#dbe9f0", "#bfd3df", "きつね"), ("#b5dc92", "#8fc878", "#64a85c", "うさぎ"),
            ("#74c878", "#43a562", "#2b8450", "かめ"), ("#e6bf62", "#d6963f", "#b0702c", "たぬき")
        ]
        let look = looks[S]
        var o = PictureLayer()
        heaven(&o)
        clouds(&o)
        shooting(&o)
        o.pa("M-10 92L48 46Q58 40 70 46L132 92Z", nt(S == 0 ? "#9fb9cc" : "#7fa0bd"))
        o.pa("M32 59L48 46Q58 40 70 46L87 59L77 57L69 65L60 57L51 66L42 57Z", nt("#fff", 0.5))
        o.pa("M0 92Q70 68 150 88T350 78V130H0Z", nt(look.far))
        o.pa("M0 104Q90 84 200 101T350 95V130H0Z", nt(look.middle))
        cabin(&o, isWinter: S == 0, isOff: isOff)
        o.pa("M0 113Q90 97 200 110T350 105V130H0Z", nt(look.near))
        if S == 0 { o.ln("M20 119q40 -8 90 -4M150 120q40 -2 80 2", nt("#dbe9f0"), 2) }
        tree(&o, 24, 112, 1.1)
        tree(&o, 328, 110, 1.25)
        tree(&o, S == 0 ? 142 : 150, 106, S == 0 ? 0.72 : 0.7)

        let fx = Self.hidingPlace(season: S), age = input.tapAge, isFound = input.isFound
        let pop = isFound ? min(1, age / 0.35) : 0, peek = !isFound && !input.isStill ? max(0, sin(seconds * 1.1) - 0.3) * 0.35 : 0.12
        let up = isFound ? 0.55 + pop * 0.45 : 0.16 + peek
        let jump = isFound && age < 1.4 ? abs(sin(age * 7)) * 9 * (1 - age / 1.4) : 0, rustle = isFound ? 0 : wave(9) * peek * 3
        o.group([.move(fx, f1(118 - up * 26 - jump)), .scale(1.05, 1.05)]) { animal(&$0, S, isUp: isFound) }
        if S == 0 {
            for (d, y, r) in [(-14.0, 122.0, 12.0), (2, 120, 14), (18, 123, 11)] { o.cir(fx + d + rustle, y, r, nt("#fff", 0.8)) }
            o.rec(fx - 28, 124, 62, 8, nt("#f5fafc"))
        } else {
            for (i, bush) in [(-17.0, 122.0, 9.0), (-6, 119, 10), (7, 119, 10), (18, 122, 9)].enumerated() {
                let (d, y, r) = bush
                o.cir(fx + d + rustle, y, r, nt(i % 2 == 1 ? look.far : look.middle))
                if S == 1 { o.cir(fx + d, y - 3, 1.8, nt("#fff")) }
                if S == 3 { o.cir(fx + d, y - 3, 1.7, nt("#cc3f30")) }
            }
        }
        switch S {
        case 0: snowman(&o)
        case 1: tulips(&o)
        case 2: sunflowers(&o)
        default: acorns(&o)
        }
        if S != 2 { falling(&o, S) }
        if isFound {
            o.label(fx, 46, "\(look.animal)を見つけた！", "#206045", tail: 1)
            if age < 1.2 {
                for i in 0..<10 {
                    let r = Double(i) * 0.628
                    o.star5(fx + cos(r) * age * 34, 92 + sin(r) * age * 26, 3.6, "#ffd23f", op: 1 - age / 1.2)
                }
            }
        }
        if isOff { zzz(&o, 212, 58) }
        party(&o, 196, 60)
        return o
    }

    /// 動物が隠れている場所の、左からの位置。押せる範囲は、この前後36と、上から78〜130
    static func hidingPlace(season: Int) -> Double { [272, 270, 96, 278][season] }

    private func cabin(_ o: inout PictureLayer, isWinter: Bool, isOff: Bool) {
        if night > 0.3, !isOff { o.glow(196, 92, 34, 0.9) }
        o.rec(180, 82, 32, 22, nt(isWinter ? "#8a5d3b" : "#a9764a"), 1)
        o.ln("M180 88h32M180 94h32", nt("#6b4a35"), 1)
        o.pa("M174 84L196 66L218 84Z", nt(isWinter ? "#fff" : "#b5432f", 0.7))
        o.rec(204, 66, 5, 10, nt("#7b5b3e"))
        o.rec(185, 89, 8, 8, isOff ? nt("#33406e") : night > 0.3 ? "#ffe08a" : nt("#a9d4e8"), 1)
        o.rec(200, 90, 8, 14, nt("#6b4a35"), 1)
        guard !isOff else { return }
        for i in 0..<3 {
            let k = (seconds * 0.22 + Double(i) / 3).truncatingRemainder(dividingBy: 1)
            o.cir(206 + k * 9, 64 - k * 20, 2 + k * 4, nt("#fff", 0.5), op: (1 - k) * 0.6)
        }
    }

    private func tree(_ o: inout PictureLayer, _ x: Double, _ y: Double, _ k: Double) {
        o.group([.move(x, y), .scale(k, k)]) {
            $0.ell(0, 1, 11, 2.4, "#000", op: 0.12)
            $0.rec(-2.2, -14, 4.4, 15, nt("#7b5b3e"))
            if input.season == 0 {
                for i in 0..<3 {
                    let d = Double(i), y = -9 - d * 10
                    $0.pa("M\(-15 + d * 3.4) \(y)L0 \(-28 - d * 10)L\(15 - d * 3.4) \(y)Z", nt("#3a7d5c"))
                    $0.pa("M\(-7 + d * 1.5) \(-19 - d * 10)L0 \(-28 - d * 10)L\(7 - d * 1.5) \(-19 - d * 10)L2 \(-17 - d * 10)Z", nt("#fff", 0.6))
                }
            } else {
                let leaves: [[PictureColor]] = [["#f7b6cd", "#f3a3c0", "#fbcfde", "#fff0f5"], ["#3f9a56", "#35894b", "#52b368", "#7ccf87"],
                                                ["#e06a34", "#cc4a30", "#f0903a", "#ffc05a"]]
                for (j, ball) in [(-9.0, -20.0, 10.0), (9, -20, 10), (0, -30, 12), (-3, -33, 5)].enumerated() {
                    $0.cir(ball.0, ball.1, ball.2, nt(leaves[input.season - 1][j]))
                }
            }
        }
    }

    // MARK: - 動物

    private func animal(_ o: inout PictureLayer, _ kind: Int, isUp: Bool) {
        let E: PictureColor = "#2b1a10"
        func q(_ color: PictureColor) -> PictureColor { nt(color, 0.5) }
        func eye(_ a: Double) {
            o.cir(a, 3, isUp ? 2 : 1.7, E)
            if isUp { o.cir(a + 0.7, 2.3, 0.7, "#fff") }
        }
        func cheek(_ a: Double) { o.cir(a, 7, 1.9, "#ff9f8a", op: 0.6) }
        switch kind {
        case 0:
            let fur = q("#ee9a46")
            o.pa("M10 14Q26 14 25 -2Q31 12 17 22Z", fur)
            o.pa("M25 -2Q31 6 25 13Q23 6 25 -2Z", "#fff")
            o.pa("M-11 24Q-13 2 0 2Q13 2 11 24Z", fur)
            o.pa("M-13 1L-12 -14L-2 -5Z", fur)
            o.pa("M13 1L12 -14L2 -5Z", fur)
            o.pa("M-10.4 -4L-10 -10L-5.6 -6Z", q("#5b3524"))
            o.pa("M10.4 -4L10 -10L5.6 -6Z", q("#5b3524"))
            o.ell(0, 3, 13, 10, fur)
            o.pa("M-12 4Q-6 2 0 7Q6 2 12 4Q8 14 0 14Q-8 14 -12 4Z", "#fff")
            eye(-5.4)
            eye(5.4)
            o.cir(0, 8.4, 1.7, E)
            cheek(-9)
            cheek(9)
        case 1:
            let fur = q("#fff")
            o.pa("M-9 24Q-12 8 0 8Q12 8 9 24Z", fur)
            o.rec(-8.4, -18, 6, 20, fur, 3)
            o.rec(2.4, -18, 6, 20, fur, 3)
            o.rec(-6.8, -15, 2.8, 14, "#ffc0c8", 1.4)
            o.rec(4, -15, 2.8, 14, "#ffc0c8", 1.4)
            o.ell(0, 4, 12, 9.6, fur)
            eye(-5)
            eye(5)
            o.pa("M-1.6 6.6h3.2l-1.6 2z", "#e8808c")
            cheek(-8.6)
            cheek(8.6)
        case 2:
            let skin = q("#d3ec9a")
            o.cir(18, 12, 6.4, skin)
            eye(19)
            o.ln("M17 15.4q2.4 1.6 4.6 0", E, 1.1)
            o.ell(-11, 21, 4.6, 3, skin)
            o.ell(10, 21, 4.6, 3, skin)
            o.pa("M-16 20Q-16 -2 0 -2Q16 -2 16 20Z", q("#b98a4a"))
            o.ln("M-7 19L-4 6H5L8 19M-4 6L-8 1M5 6L8 1M-15 13H-6M7 13H15", q("#84602f"), 1.8)
        default:
            let fur = q("#9a7356")
            o.pa("M11 14Q27 14 25 1Q31 14 18 23Z", fur)
            o.ln("M22 6l5 3M20 11l6 4", q("#5a4030"), 2.6)
            o.pa("M-11 24Q-13 4 0 4Q13 4 11 24Z", fur)
            o.ell(0, 18, 7, 7, q("#e3cba8"))
            o.cir(-9, -5, 4, q("#6d4e3a"))
            o.cir(9, -5, 4, q("#6d4e3a"))
            o.ell(0, 3, 13, 10, fur)
            o.ell(-5.6, 3.4, 4.8, 3.8, q("#4a3325"))
            o.ell(5.6, 3.4, 4.8, 3.8, q("#4a3325"))
            o.cir(-5, 3, 2, "#fff")
            o.cir(5, 3, 2, "#fff")
            o.cir(-4.8, 3.2, 1.2, E)
            o.cir(4.8, 3.2, 1.2, E)
            o.ell(0, 8.4, 4.4, 3.2, q("#e3cba8"))
            o.cir(0, 7.2, 1.6, E)
        }
    }

    // MARK: - 季節のもの

    private func snowman(_ o: inout PictureLayer) {
        let snow = nt("#fff", 0.7), twig = nt("#7b5b3e"), scarf = nt("#e0533f"), hat = nt("#3b4a68"), sway = wave(2.4) * 14
        o.group([.move(96, 119)]) {
            $0.ell(0, 1, 15, 2.6, "#000", op: 0.1)
            $0.cir(0, -9, 12, snow)
            $0.cir(0, -28, 9, snow)
            $0.ln("M-11 -13l-10 -7M-19 -21l-5 1M-19 -21l1 -5", twig, 2)
            $0.group([.rotate(f1(sway), 11, -13)]) { $0.ln("M11 -13l10 -8M19 -22l5 0M19 -22l-1 -5", twig, 2) }
            $0.rec(-9, -22.6, 18, 4.6, scarf, 2.2)
            $0.rec(3, -21, 4.6, 10, scarf, 1.6)
            $0.cir(-3, -30, 1.4, "#1f2a22")
            $0.cir(3, -30, 1.4, "#1f2a22")
            $0.pa("M0 -28.6l9 1.8l-9 1.6z", "#f08a3a")
            $0.rec(-9, -37, 18, 3.2, hat, 1.4)
            $0.rec(-6, -47, 12, 11, hat, 1.4)
            $0.rec(-6, -39.4, 12, 2.4, scarf)
        }
        // 門松
        for (x, h) in [(232.0, 24.0), (240, 34), (248, 26)] {
            o.rec(x - 3.6, 119 - h, 7.2, h, nt("#59a86a"), 1)
            o.ell(x, 119 - h, 3.6, 1.6, nt("#a5d68e"))
        }
        o.rec(226, 109, 28, 12, nt("#d8b67e"), 2.4)
        o.ln("M226 113h28M226 117h28", nt("#b08a52"), 1.4)
        o.cir(240, 109, 3.4, scarf)
    }

    private func tulips(_ o: inout PictureLayer) {
        let colors: [PictureColor] = ["#f0566c", "#ffd04a", "#f08ab8"]
        for (i, x) in [40.0, 62, 118, 230, 306].enumerated() {
            o.group([.move(x, 119 + Double(i % 2) * 4)]) {
                $0.ln("M0 0v-9", nt("#4f9a5e"), 1.8)
                $0.pa("M-4.4 -9Q-4.4 -17 -2 -14Q0 -19 2 -14Q4.4 -17 4.4 -9Q0 -6 -4.4 -9Z", nt(colors[i % 3]))
            }
        }
        for i in 0..<2 {
            let x = 70 + Double(i) * 120 + wave(0.6, i) * 30, y = 74 + wave(1.1, i) * 12, f = abs(wave(9, i)) * 5
            o.ell(x - 3, y, 1 + f * 0.7, 4.4, nt("#ffd04a"))
            o.ell(x + 3, y, 1 + f * 0.7, 4.4, nt("#ffe08a"))
            o.rec(x - 0.6, y - 3.4, 1.2, 7, "#5b3524", 0.6)
        }
    }

    private func sunflowers(_ o: inout PictureLayer) {
        for (i, flower) in [(214.0, 34.0), (234, 42), (256, 32)].enumerated() {
            let (x, h) = flower
            o.ln("M\(x) 122V\(122 - h)", nt("#3f8a4c"), 2.8)
            o.ell(x + 6, 122 - h * 0.45, 6, 2.8, nt("#59b86c"), .rotate(-24, x + 6, 122 - h * 0.45))
            o.group([.move(x, 120 - h), .rotate(f1(wave(0.9, i) * 5), 0, 0)]) {
                for j in 0..<12 { $0.ell(0, -9, 3, 5.6, nt("#ffcf3a"), .rotate(Double(j) * 30, 0, 0)) }
                $0.cir(0, 0, 6, nt("#7b4a22"))
                $0.cir(-1.4, -1.4, 2, nt("#9a6232"))
            }
        }
        guard night > 0.4 else { return }
        for i in 0..<9 { o.glow(40 + Double(i) * 34 + wave(0.5, i) * 14, 84 + wave(0.8, i * 2) * 14, 7, 0.5 + 0.5 * wave(2, i)) }
    }

    private func acorns(_ o: inout PictureLayer) {
        for (i, spot) in [(52.0, 122.0), (66, 125), (140, 122), (236, 124), (312, 122)].enumerated() {
            let (x, y) = spot
            if i % 2 == 1 {
                o.pa("M\(x - 6) \(y)q0 -9 6 -9q6 0 6 9z", nt("#cc4a30"))
                o.rec(x - 1.8, y, 3.6, 5, nt("#fbeed6"), 1)
                o.cir(x - 2, y - 5, 1.1, "#fff")
                o.cir(x + 2, y - 3, 1.1, "#fff")
            } else {
                o.ell(x, y, 5, 3.6, nt("#8a5a34"))
                o.pa("M\(x - 5) \(y - 1)q5 -6 10 0z", nt("#6b4226"))
            }
        }
    }

    /// 雪・花びら・落ち葉
    private func falling(_ o: inout PictureLayer, _ S: Int) {
        let leaves: [PictureColor] = ["#f0903a", "#e0533f", "#ffc05a"]
        for i in 0..<(S == 0 ? 34 : 18) {
            let d = Double(i), v = input.isStill ? d * 13 : seconds * (S == 0 ? 9 + Double(i % 3) * 4 : 9) + d * 31
            let y = (v + d * 17).truncatingRemainder(dividingBy: 138) - 4, x = (d * 53 + wave(0.9, i) * 9 + v * 0.35).truncatingRemainder(dividingBy: 356)
            if S == 0 {
                o.cir(x, y, 1 + Double(i % 3) * 0.8, "#fff", op: 0.95 - Double(i % 3) * 0.15)
            } else {
                o.ell(x, y, 3.2, 1.9, nt(S == 1 ? "#ffd3e0" : leaves[i % 3], 0.6), .rotate(f1((v * 8).truncatingRemainder(dividingBy: 360)), f1(x), f1(y)))
            }
        }
    }
}
