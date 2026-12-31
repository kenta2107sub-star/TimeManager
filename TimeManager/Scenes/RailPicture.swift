import Foundation

extension PicturePainter {
    /// 月：列車。1つの駅が1つの約束。守ると動物が1匹乗る。始めるまで発車しない
    func rail() -> PictureLayer {
        var x = 24.0, stopped: Station?, lastEnd = 330.0, lastX = 24.0, isOver = stations.isEmpty
        if isOver {
            x = t < 1410 ? 24 + max(0, t - 360) / 1050 * 290 : 360
        } else {
            isOver = true
            for p in stations {
                if p.state == .yet {
                    x = lastX + (p.x - lastX) * max(0, min(1, (t - lastEnd) / (p.start - lastEnd)))
                    isOver = false
                    break
                }
                if p.state != .done {
                    x = p.x
                    stopped = p
                    isOver = false
                    break
                }
                lastEnd = p.ended
                lastX = p.x
            }
            if isOver { x = lastX + (t - lastEnd) / 6 * 58 }
        }
        let isHome = isOver && x >= 346, isRunning = stopped == nil && !isHome, w = waiting, lv = w.map(level) ?? 0
        let shake = w != nil && lv == 2 ? wave(26) * 0.7 : 0, hot = poke(1.4)

        var o = PictureLayer()
        heaven(&o)
        clouds(&o)
        shooting(&o)
        railScenery(&o, isHome: isHome)
        for p in stations { platform(&o, p, isHome: isHome) }

        o.rec(314, 84, 32, 23, nt("#f6e9d2"), 1)
        o.pa("M308 86L330 67L352 86Z", nt("#b5432f", 0.7))
        o.rec(336, 68, 5, 11, nt("#8b6a55"))
        o.rec(320, 91, 9, 9, isHome ? nt("#33406e") : night > 0.3 ? "#ffe08a" : nt("#a9d4e8"), 1)
        o.rec(333, 93, 8, 14, nt("#7b5b3e"), 1)
        if night > 0.3, !isHome { o.glow(325, 95, 24, 0.8) }

        if !isHome {
            let roll = isRunning ? (seconds * 300).truncatingRemainder(dividingBy: 360) : hot * 90
            let jump = hot * abs(sin(input.tapAge * 12)) * 5
            o.group([.move(f1(x + shake), f1(113 + (isRunning ? wave(13) * 0.5 : 0) - jump))]) {
                if night > 0.2 { $0.pa("M22 -15L74 -27V6L22 -10Z", "#fff3b0", op: 0.1 + night * 0.2) }
                train(&$0, roll: roll)
            }
            let puffs = isRunning ? 6 : w != nil ? 2 + lv * 2 : 4
            for i in 0..<puffs {
                let speed = isRunning ? 0.55 : 0.28 + Double(lv) * 0.12
                let q = (seconds * speed + Double(i) / Double(puffs)).truncatingRemainder(dividingBy: 1)
                o.cir(x + 15 - q * (isRunning ? 44 : 6) + wave(1, i) * 2, 79 - q * 26, 2.4 + q * 7, nt("#fff", 0.55), op: (1 - q) * 0.75)
            }
            if hot != 0 { o.label(x + 16, 42, "ポッポー", "#206045") }
        }
        if let w = waitingToTell { o.label(w.x - 6, 38, minutesWaited(w) < 1 ? "発車の時刻です" : "出発待ち \(minutesWaited(w))分", "#a6402f", tail: 3) }
        for i in 0..<24 {
            let sway = wave(1.2, i)
            o.ln("M\(i * 15 + 3) 130q\(f1(1 + sway)) -6 \(f1(3 + sway)) -8", nt("#4f8f56"), 1.8)
        }
        if isHome { zzz(&o, 328, 58) }
        party(&o, 318, 60)
        return o
    }

    private func railScenery(_ o: inout PictureLayer, isHome: Bool) {
        o.pa("M0 84L38 58L74 80L112 52L160 84L214 60L262 84L306 56L350 82V130H0Z", nt("#a9c4d6").mixed(with: skyLow, 0.45))
        o.pa("M0 94Q46 66 104 86T222 80T350 86V130H0Z", nt("#93c587"))
        let roofs: [PictureColor] = ["#d8574a", "#3f86c4", "#c98a3b"]
        for (i, house) in [(20.0, 84.0), (66, 80), (146, 84), (236, 80), (292, 83)].enumerated() {
            let (a, b) = house
            o.rec(a, b - 5, 7, 6, nt("#f4e6cf"), 0.5)
            o.pa("M\(a - 1.5) \(b - 4.5)l5 -4.5l5 4.5z", nt(roofs[i % 3]))
            if night > 0.3, !isHome {
                o.rec(a + 2.3, b - 3.4, 2.4, 2.4, "#ffe08a")
                o.glow(a + 3.5, b - 2.2, 8, 0.7)
            }
        }
        o.pa("M0 102Q76 82 168 97T350 92V130H0Z", nt("#6fae70"))
        for (i, a) in [8.0, 88, 172, 254, 322].enumerated() {
            let k = 1 + Double(i % 2) * 0.18
            o.group([.move(a, 100), .scale(k, k)]) {
                $0.rec(-1.6, -9, 3.2, 10, nt("#7b5b3e"))
                $0.cir(0, -15, 8.5, nt("#3c8552"))
                $0.cir(-2.5, -17.5, 4.5, nt("#58a567"))
            }
        }
        o.rec(0, 104, 350, 26, nt("#bda27a"))
        o.rec(0, 104, 350, 3, nt("#d6bd94"))
        for i in 0..<30 { o.rec(Double(i) * 12 + 1, 109.5, 6, 7.5, nt("#7a5c40"), 1) }
        o.rec(0, 108.6, 350, 2.2, nt("#8c949b", 0.7))
        o.rec(0, 115, 350, 2.2, nt("#8c949b", 0.7))
    }

    /// 駅と旗。守ると緑、遅れるとオレンジの旗が上がる
    private func platform(_ o: inout PictureLayer, _ p: Station, isHome: Bool) {
        let x = p.x, roofs: [PictureColor] = ["#d8574a", "#3f86c4", "#d98a2b", "#7a62c9"]
        if night > 0.3, !isHome { o.glow(x, 92, 30, 0.85) }
        o.rec(x - 22, 100, 44, 7, nt("#efe6d2"), 1.5)
        o.rec(x - 22, 104, 44, 3, nt("#c9b48f"))
        o.rec(x - 17, 82, 3, 19, nt("#6b4f3a"))
        o.rec(x + 14, 82, 3, 19, nt("#6b4f3a"))
        o.pa("M\(x - 25) 83L\(x - 16) 73H\(x + 16)L\(x + 25) 83Z", nt(roofs[p.index % 4], 0.7))
        o.rec(x - 25, 82, 50, 2.6, nt("#fff", 0.6), 1)
        let fx = x + 21, fl = wave(3, p.index) * 2, isLate = p.late > 0
        o.rec(fx, 60, 1.8, 41, nt("#5b6570"))
        if p.state == .waiting {
            o.glow(fx + 1, 62, 15, 0.7 + 0.3 * wave(6), red: true)
            o.cir(fx + 1, 62, 4, "#ff4b3a")
        } else if p.isIn {
            o.pa("M\(fx + 1.8) 60q8 \(-2 + fl) 18 1v12q-10 \(-2 - fl) -18 1z", isLate ? "#f5a83a" : "#35b56c")
            if isLate { o.cir(fx + 11, 67, 2.4, "#fff") } else { o.star5(fx + 11, 67, 4.2, "#fff") }
        } else {
            o.cir(fx + 1, 62, 3, nt("#dfe6e0"))
        }
    }

    private func rider(_ o: inout PictureLayer, _ x: Double, _ y: Double, _ i: Int) {
        let colors: [PictureColor] = ["#c98b5a", "#ffffff", "#9aa5ad", "#f0a23c"], q = nt(colors[i % 4], 0.35)
        switch i % 4 {
        case 0:
            o.cir(x - 2.6, y - 3, 1.6, q)
            o.cir(x + 2.6, y - 3, 1.6, q)
        case 1:
            o.rec(x - 2.8, y - 8.5, 2, 6, q, 1)
            o.rec(x + 0.8, y - 8.5, 2, 6, q, 1)
        default:
            o.pa("M\(x - 3.6) \(y - 1)l.4 -4.6l3 2zM\(x + 3.6) \(y - 1)l-.4 -4.6l-3 2z", q)
        }
        o.cir(x, y, 3.7, q)
        o.cir(x - 1.3, y - 0.4, 0.65, "#1f2a22")
        o.cir(x + 1.3, y - 0.4, 0.65, "#1f2a22")
    }

    private func train(_ o: inout PictureLayer, roll: Double) {
        let lit: PictureColor = night > 0.3 ? "#ffe9a6" : "#dff2fa", riders = stations.filter(\.isIn).count
        func wheel(_ o: inout PictureLayer, _ a: Double, _ b: Double, _ r: Double) {
            o.group([.move(a, b)]) {
                $0.cir(0, 0, r, "#20262b")
                $0.cir(0, 0, r * 0.62, "#cf4a34")
                $0.line("M\(-r) 0H\(r)M0 \(-r)V\(r)", "#f3d9c8", 0.9, .rotate(f1(roll), 0, 0))
            }
        }
        for c in 0..<2 {
            let a = -46 - Double(c) * 32
            o.rec(a, -21, 29, 17, nt(c == 1 ? "#e0a63a" : "#2f8f5b", 0.45), 3)
            o.rec(a, -9.5, 29, 3, nt("#fff", 0.4))
            o.rec(a - 1, -23.5, 31, 4, nt(c == 1 ? "#b97f1f" : "#1b5f3b", 0.45), 2)
            for (j, b) in [4.0, 16].enumerated() {
                o.rec(a + b, -18, 9, 8, lit, 1.5)
                let seat = c * 2 + (1 - j)
                if seat < riders { rider(&o, a + b + 4.5, -12.4, seat) }
            }
            wheel(&o, a + 6, -2.6, 3.4)
            wheel(&o, a + 23, -2.6, 3.4)
            o.rec(a + 29, -6, 3.4, 2, "#20262b")
        }
        let red = nt("#cf3f2c", 0.4), dark = nt("#7d2619", 0.4), gold = nt("#f0c040", 0.4)
        o.rec(-14, -26, 14, 21, red, 2)
        o.rec(-16.5, -29, 19, 4, dark, 2)
        o.rec(-11, -22.5, 8, 7.5, lit, 1.2)
        o.rec(-2, -19.5, 23, 14, red, 7)
        o.rec(-1, -18, 21, 3, "#fff", 1.5, op: 0.28)
        o.rec(5, -20, 1.8, 15, gold)
        o.rec(12, -20, 1.8, 15, gold)
        o.pa("M12 -20l-1.2 -10h8l-1.2 10z", nt("#33383d", 0.4))
        o.rec(9.6, -32, 10.6, 3, gold, 1.5)
        o.cir(4, -21, 3, gold)
        o.pa("M20 -7h7l-3 6h-6z", dark)
        o.cir(21.4, -13, 2.8, night > 0.2 ? "#fff6cf" : "#f7dd8a")
        for a in [-8.0, 3, 14] { wheel(&o, a, -3.8, 4.6) }
        o.ln("M-8 \(f1(-3.8 + sin(roll * .pi / 180) * 2))H14", "#dfe5e8", 1.5)
    }
}
