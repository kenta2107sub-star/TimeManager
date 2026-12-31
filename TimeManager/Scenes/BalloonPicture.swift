import Foundation

extension PicturePainter {
    /// 気球が通る場所と、着く日数
    private static let places: [(name: String, day: Int)] = [("東京", 1), ("富士山", 4), ("京都", 9), ("鳥取砂丘", 14), ("宮島", 20), ("沖縄", 30)]

    /// 土：気球で日本一周。約束を守った日の数だけ、次の場所へ進む
    func balloon() -> PictureLayer {
        let isOff = isResting, w = waiting, lv = w.map(level) ?? 0, hot = poke(1.8)
        let place = Self.places.lastIndex { days >= $0.day } ?? 0
        var o = PictureLayer()
        heaven(&o)
        clouds(&o)
        shooting(&o)
        land(&o, place)
        if night < 0.5 {
            let x = f1((seconds * 9).truncatingRemainder(dividingBy: 420) - 30)
            bird(&o, x, 58)
            bird(&o, x - 14, 64, 0.8)
            bird(&o, x - 12, 53, 0.7)
        }
        let progress = stations.isEmpty ? min(1, max(0, t - 360) / 1050)
            : stations.reduce(0.0) { $0 + ($1.state == .done ? 1 : $1.state == .doing ? 0.4 : 0) } / Double(stations.count)
        var x = 34 + progress * 262, y = 68 + wave(0.7) * 3, flame = 1.0
        if let w {
            y = min(93, 68 + Double(minutesWaited(w)) * 1.5) + wave(0.7)
            flame = lv == 2 ? 0 : 0.3
        }
        if t < 400 { y = 92 }
        var isCamping = false
        if isOff {
            let k = min(1, (stations.isEmpty ? 20 : minutesSinceDone) / 8)
            y = 68 + k * 26
            flame = 0
            x = 296
            isCamping = k >= 1
        }
        y -= hot * 12

        let here = Self.places[place].name, next = Self.places.indices.contains(place + 1) ? Self.places[place + 1] : nil
        let sign = next.map { "\(here)　\($0.name)まで あと\($0.day - days)日" } ?? "\(here)　日本一周！"
        if isCamping {
            camp(&o)
            zzz(&o, 318, 82)
            party(&o, 290, 60)
            o.label(0, 108, sign, "#206045")
            return o
        }
        o.ell(x, 117, 13 - (93 - y) * 0.12, 2.6, "#000", op: 0.2 - (93 - y) * 0.003)
        o.group([.move(f1(x), f1(y)), .rotate(f1(wave(0.6) * 2.4), 0, 0), .scale(1.02, 1.02)]) { envelope(&$0, flame: flame, hot: hot) }
        if let w = waitingToTell {
            let minutes = minutesWaited(w)
            o.label(x > 200 ? x - 78 : x + 78, 60, minutes < 1 ? "出発の時刻です" : "\(["ふわふわ", "下がってきた", "着いちゃう"][lv]) \(minutes)分")
        }
        o.label(0, 108, sign, "#206045")
        party(&o, x, y - 10)
        return o
    }

    private func envelope(_ o: inout PictureLayer, flame: Double, hot: Double) {
        if night > 0.3, flame != 0 { o.glow(0, -8, 42, 0.9) }
        let colors: [PictureColor] = ["#ef5a34", "#fff3d6", "#2f9e93", "#fff3d6", "#ef5a34"]
        for (i, color) in colors.enumerated() {
            let a = Double(i) - 2.5, b = Double(i) - 1.5
            o.pa("M0 -30Q\(f1(a * 13.6)) -28 \(f1(a * 9)) -5Q\(f1(a * 5)) 8 \(f1(a * 2.8)) 13.6H\(f1(b * 2.8))Q\(f1(b * 5)) 8 \(f1(b * 9)) -5Q\(f1(b * 13.6)) -28 0 -30Z",
                 nt(color, flame != 0 ? 0.22 : 0.6))
        }
        o.pa("M4 -29Q30 -24 22 -5Q13 8 7 13.6H4Q12 0 14 -10Q14 -24 4 -29Z", "#000", op: 0.12)
        o.ell(-10, -17, 3.4, 7, "#fff", op: 0.35, .rotate(18, -10, -17))
        o.rec(-7.4, 12.6, 14.8, 2.4, nt("#b5432f", 0.5), 1.2)
        o.ln("M-6 15L-5 23M6 15L5 23M0 15V23", nt("#6b4a35"), 1.1)
        o.rec(-7.4, 23, 14.8, 10.4, nt("#b8814f", 0.6), 2.4)
        o.ln("M-7 26.5h14M-7 29.6h14", nt("#96653c", 0.6), 1)
        o.cir(-2.4, 20.6, 3.6, nt("#f6d0a8", 0.35))
        o.pa("M-6.4 19.6a4 4 0 0 1 8 0z", nt("#3f86c4", 0.4))
        o.cir(-3.4, 20.8, 0.6, "#2b1a10")
        o.cir(-1.2, 20.8, 0.6, "#2b1a10")
        o.ln(hot != 0 ? "M1 22l5 \(f1(-6 + wave(14) * 2))" : "M1 23l4 2", nt("#3f86c4", 0.4), 2)
        if flame != 0 || hot != 0 {
            o.pa("M-3 17Q0 \(f1(15 - (9 * flame + hot * 8) - wave(13) * 1.6)) 3 17Z", "#ffb52e")
            o.pa("M-1.4 17Q0 \(f1(16 - 5 * flame)) 1.4 17Z", "#fff3b0")
        }
    }

    private func camp(_ o: inout PictureLayer) {
        o.glow(262, 112, 26, 0.5 + 0.12 * wave(5))
        o.pa("M286 118L308 88L330 118Z", nt("#f08a3a", 0.55))
        o.pa("M308 88L330 118H318Z", "#000", op: 0.14)
        o.pa("M301 118L308 98L315 118Z", nt("#7a3d1a", 0.6))
        o.ln("M308 88v-5", nt("#6b4a35"), 1.6)
        o.ln("M256 118l12 -4M268 118l-12 -4", nt("#7b5b3e", 0.5), 2.6)
        o.pa("M258 114Q256 \(f1(106 + wave(6))) 262 \(f1(102 - wave(7) * 1.4))Q268 \(f1(106 - wave(6))) 266 114Z", "#ff9a3d")
        o.pa("M260 114Q260 109 262 107Q264 109 264 114Z", "#ffe08a")
        o.pa("M326 120Q322 111 334 113Q350 107 350 120Z", nt("#ef5a34", 0.6))
    }

    // MARK: - 場所

    private func land(_ o: inout PictureLayer, _ place: Int) {
        switch place {
        case 0: tokyo(&o)
        case 1: fuji(&o)
        case 2: kyoto(&o)
        case 3: tottori(&o)
        case 4: miyajima(&o)
        default: okinawa(&o)
        }
    }

    private func tokyo(_ o: inout PictureLayer) {
        let walls: [PictureColor] = ["#b3c6d6", "#c8d6e0", "#a3b8ca"]
        let buildings: [(Double, Double, Double)] = [(0, 70, 26), (24, 82, 22), (128, 62, 22), (148, 76, 28), (178, 66, 22), (202, 54, 24), (226, 74, 30),
                                                     (258, 60, 24), (284, 78, 28), (312, 66, 38)]
        for (j, b) in buildings.enumerated() {
            let (x, y, w) = b
            o.rec(x, y, w, 70, nt(walls[j % 3]))
            o.rec(x + w * 0.72, y, w * 0.28, 70, "#000", 0, op: 0.08)
            for z in 0..<6 where (z * 5 + j * 3) % 7 < 4 {
                o.rec(x + 4 + Double(z % 2) * 10, y + 7 + Double(z >> 1) * 11, 5, 6, night > 0.3 ? "#ffdf8a" : nt("#e6f2f8"), 0.6)
            }
        }
        let red = nt("#ef5a34", 0.35), white = nt("#fff", 0.3)
        if night > 0.3 { o.glow(82, 78, 46, 0.8) }
        o.pa("M64 116Q78 84 81 40H84Q87 84 101 116H94Q86 100 82.5 100T71 116Z", red)
        o.ln("M71 104L93 92M94 104L72 92M75 90L90 78M90 90L75 78M78 74L87 64M87 74L78 64", white, 1.2)
        o.rec(72, 88, 21, 5, white, 1)
        o.rec(77, 64, 11, 4, white, 1)
        o.ln("M82.5 41V28", red, 2)
        o.pa("M0 113Q100 106 200 112T350 109V130H0Z", nt("#7fae7c"))
        for x in [20.0, 50, 116, 170, 240, 300] { o.cir(x, 113, 7, nt("#5a9a62")) }
    }

    private func fuji(_ o: inout PictureLayer) {
        o.pa("M-20 106L62 38Q76 30 92 38L186 106Z", nt("#6b8fb8"))
        o.pa("M92 38L186 106H120Q104 70 80 34Q87 34 92 38Z", "#000", op: 0.1)
        o.pa("M36 60L62 38Q76 30 92 38L121 60L108 57L98 67L87 57L77 69L66 57L53 66Z", nt("#fff", 0.55))
        o.pa("M0 98Q80 86 170 97T350 92V130H0Z", nt("#6fae70"))
        o.ell(206, 113, 118, 10, nt("#8fd0ee"))
        o.ln("M120 112h40M176 116h54M250 111h36", nt("#d6f1fb"), 1.6)
        for (j, x) in [12.0, 32, 300, 322, 342].enumerated() {
            o.pa("M\(x - 9) 108L\(x) \(80 - Double(j % 2) * 6)L\(x + 9) 108Z", nt(j % 2 == 1 ? "#3f8a57" : "#2f7548"))
        }
    }

    private func kyoto(_ o: inout PictureLayer) {
        o.pa("M0 90Q90 62 190 82T350 74V130H0Z", nt("#86a873"))
        o.rec(0, 108, 350, 22, nt("#d8c7a0"))
        if night > 0.3 { o.glow(76, 84, 50, 0.75) }
        for j in 0..<5 {
            let y = 108 - Double(j) * 14.4, w = 27 - Double(j) * 3
            o.rec(76 - w * 0.62, y - 10, w * 1.24, 10, nt("#c04c36", 0.7))
            o.rec(76 - w * 0.4, y - 8, w * 0.8, 5.6, night > 0.3 ? "#ffe08a" : nt("#fbeed6"))
            o.pa("M\(f1(76 - w * 1.35)) \(f1(y - 8.6))Q\(76 - w) \(f1(y - 12)) \(f1(76 - w * 0.7)) \(f1(y - 15.4))H\(f1(76 + w * 0.7))"
                + "Q\(76 + w) \(f1(y - 12)) \(f1(76 + w * 1.35)) \(f1(y - 8.6))Z", nt("#4d5561", 0.6))
        }
        o.ln("M76 37V25", nt("#e0b13c"), 2.4)
        for (j, tree) in [(14.0, 100.0), (36, 104), (134, 102), (186, 99), (240, 103), (286, 98), (330, 102)].enumerated() {
            let (x, y) = tree, isOdd = j % 2 == 1
            o.rec(x - 1.8, y, 3.6, 13, nt("#6b4a35"))
            o.cir(x - 7, y - 3, 9, nt(isOdd ? "#e0533f" : "#f08a3a"))
            o.cir(x + 7, y - 3, 9, nt(isOdd ? "#f08a3a" : "#cc3f30"))
            o.cir(x, y - 10, 9.5, nt("#ea6a34"))
        }
        for j in 0..<5 {
            let v = (seconds * 7 + Double(j) * 26).truncatingRemainder(dividingBy: 110), x = (Double(j) * 71 + v * 0.6).truncatingRemainder(dividingBy: 350)
            o.ell(x, 24 + v, 2.6, 1.5, nt("#f08a3a"), .rotate(f1(v * 5), f1(x), f1(24 + v)))
        }
    }

    private func tottori(_ o: inout PictureLayer) {
        o.rec(0, 80, 350, 20, nt("#3f9fd0"))
        o.ln("M20 88h30M96 91h26M230 86h34M300 90h26", nt("#a9dcf2"), 1.5)
        o.pa("M0 104Q70 58 164 96T350 80V130H0Z", nt("#eec67c"))
        o.pa("M74 78Q122 80 164 96Q120 100 86 120Q94 94 74 78Z", nt("#d29f52"))
        o.pa("M0 119Q120 98 230 112T350 104V130H0Z", nt("#f8dba0"))
        o.ln("M20 124q30 -8 60 -2M130 118q30 -4 60 2M240 120q30 -6 70 -2", nt("#e6c07c"), 1.5)
        for (x, y, k) in [(196.0, 106.0, 1.25), (232, 108, 1)] {
            o.group([.move(x, y), .scale(k, k)]) {
                $0.ell(0, 9, 18, 2, "#000", op: 0.12)
                $0.pa("M-16 0Q-16 -9 -10 -10Q-7 -18 -3 -10Q1 -18 5 -10Q12 -9 12 0Z", nt("#b8814f"))
                $0.pa("M-9 -11Q-3 -14 5 -11L4 -4H-8Z", nt("#e0533f"))
                $0.ln("M11 -4Q18 -5 18 -14", nt("#b8814f"), 4.4)
                $0.pa("M15 -17h10v5.4h-8z", nt("#b8814f"))
                $0.cir(20, -15, 0.9, "#2b1a10")
                $0.ln("M-12 -1V9M-6 -1V9M5 -1V9M10 -1V9", nt("#96653c"), 2.6)
            }
        }
    }

    private func miyajima(_ o: inout PictureLayer) {
        let red = nt("#ee4d33", 0.4), roof = nt("#3b4450", 0.5)
        o.pa("M0 90Q60 56 130 80T260 68T350 84V104H0Z", nt("#5f9a6c"))
        o.rec(0, 94, 350, 36, nt("#46a3cc"))
        if night > 0.3 { o.glow(76, 78, 50, 0.65) }
        for j in 0..<8 { o.ln("M\(f1((Double(j) * 53 + seconds * 5).truncatingRemainder(dividingBy: 380) - 24)) \(100 + j % 4 * 7)h24", nt("#b6e4f2"), 1.6) }
        o.rec(48, 52, 8, 60, red, 1.5)
        o.rec(96, 52, 8, 60, red, 1.5)
        o.rec(38, 62, 76, 6, red, 1)
        o.pa("M26 50Q76 43 126 50L122 41Q76 36 30 41Z", red)
        o.pa("M27 41Q76 34 125 41L124 37Q76 30 28 37Z", roof)
        o.rec(40, 86, 4.4, 26, red)
        o.rec(108, 86, 4.4, 26, red)
        o.rec(71.5, 50, 9, 13, roof, 1)
        o.rec(73, 51.5, 6, 10, nt("#e0b13c"))
        for x in [48.0, 96] { o.rec(x, 114, 8, 8, red, 0, op: 0.3) }
        o.group([.move(292, 112)]) {
            $0.pa("M-14 0h28l-5 7h-18z", nt("#a9764a"))
            $0.rec(-1, -18, 2, 18, nt("#6b4a35"))
            $0.pa("M2 -17Q13 -10 2 -3z", nt("#fff", 0.6))
        }
    }

    private func okinawa(_ o: inout PictureLayer) {
        o.rec(0, 78, 350, 52, nt("#2fc6c9"))
        o.rec(0, 78, 350, 8, nt("#1c82b4"))
        o.pa("M250 80Q276 66 306 72T350 74V82H250Z", nt("#5fa86a"))
        for j in 0..<5 { o.ln("M\(f1((Double(j) * 83 + seconds * 6).truncatingRemainder(dividingBy: 390) - 24)) \(90 + j % 3 * 6)h28", nt("#cbf7f2"), 1.8) }
        o.pa("M0 110Q120 95 210 108T350 100V130H0Z", nt("#fff2cf"))
        o.pa("M0 110Q120 95 210 108T350 100V103Q240 112 210 111T0 113Z", nt("#fff", 0.6))
        for (x, y, k) in [(62.0, 114.0, 1.15), (306, 110, 1.05)] {
            o.ln("M\(x) \(y)Q\(f1(x + 7 * k)) \(f1(y - 26 * k)) \(f1(x + 3 * k)) \(f1(y - 50 * k))", nt("#b07d4c"), 5 * k)
            for d in [-150, -112, -68, -30, 14, 194] {
                let a = Double(d) * .pi / 180
                o.ln("M\(f1(x + 3 * k)) \(f1(y - 50 * k))q\(f1(cos(a) * 12 * k)) \(f1(sin(a) * 11 * k - 6 * k)) \(f1(cos(a) * 25 * k)) \(f1(sin(a) * 14 * k + 5 * k + wave(1.2, d) * 1.5))",
                     nt(d % 4 != 0 ? "#2f9e5f" : "#46b974"), 5 * k)
            }
        }
        o.group([.move(152, 116)]) {
            $0.pa("M-15 0Q0 -22 15 0Z", nt("#e0533f"))
            $0.pa("M-6 0Q0 -22 6 0Z", nt("#fff", 0.6))
            $0.rec(-1, -2, 2, 12, nt("#8a5d3b"))
            $0.rec(8, 5, 18, 3.4, nt("#3f86c4"), 1.5)
        }
    }
}
