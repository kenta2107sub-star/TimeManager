import Foundation

extension PicturePainter {
    private typealias Point = (x: Double, y: Double)

    /// 玉の通り道を4つに分けたもの。約束の数に合わせて、1つの約束が受け持つ分を決める
    private static let runs: [[Point]] = {
        func lerp(_ a: Point, _ b: Point, _ m: Int = 12) -> [Point] {
            (0...m).map { let k = Double($0); return (a.x + (b.x - a.x) * k / Double(m), a.y + (b.y - a.y) * k / Double(m)) }
        }
        func arc(_ a: Point, _ b: Point, _ h: Double) -> [Point] {
            (0...12).map { let k = Double($0) / 12; return (a.x + (b.x - a.x) * k, a.y + (b.y - a.y) * k - h * 4 * k * (1 - k)) }
        }
        let loop: [Point] = (0..<25).map { let a = Double($0) / 24 * 6.283; return (206 + sin(a) * 17, 73 + cos(a) * 17) }
        return [
            lerp((24, 52), (74, 62)),
            arc((74, 62), (100, 82), 12) + arc((100, 82), (128, 82), 24) + arc((128, 82), (158, 74), 20),
            lerp((158, 74), (206, 90)) + loop + lerp((206, 90), (242, 84)),
            arc((242, 84), (258, 92), 8) + arc((258, 92), (274, 100), 8) + arc((274, 100), (290, 108), 8) + lerp((290, 108), (322, 112))
        ]
    }()

    /// 木：玉ころがし。約束を始めると門が開き、玉が1区間進む。全部終えると鐘が鳴る
    func marble() -> PictureLayer {
        let isOff = isResting, w = waiting, lv = w.map(level) ?? 0, dark = isOff ? 1 : night * 0.28, hot = poke(1.6)
        func q(_ color: PictureColor, _ k: Double = 1) -> PictureColor {
            color.lit(by: PictureColor(stringLiteral: "#ffffff").mixed(with: "#535cae", min(1, dark * k)))
        }
        var o = PictureLayer()
        o.rec(0, 0, 350, 130, paint: .vertical(q("#fff4dc"), q("#f3dcb4")))
        let dot = q("#e3c698")
        for i in 0..<18 { for j in 0..<6 { o.cir(Double(i) * 20 + 8, Double(j) * 20 + 8, 1.1, dot) } }
        if !isOff { o.glow(300, 62, 90, 0.25 + night * 0.7) }

        func cut(_ i: Int) -> Int { Int((4 * Double(i) / Double(stations.count) + 0.5).rounded(.down)) }
        func on(_ run: [Point], _ k: Double) -> Point {
            let a = max(0, min(1, k)) * Double(run.count - 1), j = Int(a.rounded(.down)), u = a - Double(j)
            let from = run[j], to = run[min(run.count - 1, j + 1)]
            return (from.x + (to.x - from.x) * u, from.y + (to.y - from.y) * u)
        }
        var ball: Point = (24, 52), isMoving = false, run: [Point] = [], progress = 0.0
        for p in stations where p.isIn {
            let k = min(1, (t - p.begun) / 14), part = Array(Self.runs[cut(p.index)..<cut(p.index + 1)].joined())
            guard !part.isEmpty else { continue }
            ball = on(part, k)
            isMoving = k < 1
            run = part
            progress = k
        }
        let spin = isMoving || hot != 0 ? seconds * 60 : 12
        o.group([.move(5, 5)], op: 0.13, isShadow: true) { machine(&$0, ball: ball, isMoving: isMoving, spin: spin, q: { q($0) }) }
        machine(&o, ball: ball, isMoving: isMoving, spin: spin, q: { q($0) })
        o.rec(0, 120, 350, 10, q("#c98f56"))
        o.rec(0, 120, 350, 2.4, q("#e6b27a"))

        let gates: [Point] = [(24, 52), (74, 62), (158, 74), (242, 84)]
        for p in stations {
            let gate = gates[min(3, cut(p.index))], x = gate.x + 11, y = gate.y
            let color: PictureColor = p.isIn ? (p.late > 0 ? "#f5a83a" : "#35b56c") : p.state == .waiting ? "#ff4b3a" : "#aeb9b0"
            if p.state == .waiting { o.glow(x, y - 15, 17, 0.7 + 0.3 * wave(6), red: true) }
            o.group([.move(x, y - 13), .rotate(p.isIn ? -78 : 0, 0, 0)]) { $0.rec(-1.8, 0, 3.6, 20, q(color, 0.4), 1.8) }
            o.cir(x, y - 15, 5, q(color, 0.3))
            if p.isIn {
                if p.late > 0 { o.cir(x, y - 15, 1.8, "#fff") } else { o.star5(x, y - 15, 3.4, "#fff") }
            }
        }
        bellAndLamp(&o, isOff: isOff, hot: hot, q: q)

        if isMoving, !run.isEmpty {
            for i in 1..<7 {
                let d = Double(i), tail = on(run, progress - d * 0.022)
                o.cir(tail.x, tail.y, 7 - d * 0.8, "#ff8a73", op: 0.32 - d * 0.045)
            }
        }
        let shake = w != nil ? wave(24) * [0.5, 1, 1.7][lv] : 0
        let jump = w != nil && lv == 2 ? -abs(wave(7)) * 7 : -hot * abs(sin(input.tapAge * 11)) * 10
        o.ell(ball.x + 1, ball.y + 7, 6, 1.8, "#000", op: 0.16)
        o.group([.move(f1(ball.x + shake), f1(ball.y - 0.5 + jump)), .rotate(isMoving ? f1((ball.x * 8).truncatingRemainder(dividingBy: 360)) : 0, 0, 0)]) {
            $0.cir(0, 0, 8, "#e8412f")
            $0.pa("M-8 0A8 8 0 0 0 8 0Z", "#c22f22")
            if isOff {
                $0.ln("M-4.4 -.5q1.6 1.6 3.2 0M1.2 -.5q1.6 1.6 3.2 0", "#3a0f0a", 1.2)
            } else {
                $0.cir(-2.8, -1, 1.7, "#fff")
                $0.cir(2.8, -1, 1.7, "#fff")
                $0.cir(-2.4, -0.8, 0.9, "#2b0f0a")
                $0.cir(3.2, -0.8, 0.9, "#2b0f0a")
            }
            $0.ell(-2.6, -5, 2.6, 1.4, "#fff", op: 0.7)
        }
        if let w = waitingToTell {
            let minutes = minutesWaited(w)
            o.label(ball.x - 40, ball.y - 44, minutes < 1 ? "いつでもどうぞ" : "\(["そわそわ", "うずうず", "もう待てない"][lv]) \(minutes)分")
        }
        if isOff { zzz(&o, 312, 98) }
        party(&o, 316, 62)
        return o
    }

    private func machine(_ o: inout PictureLayer, ball: Point, isMoving: Bool, spin: Double, q: (PictureColor) -> PictureColor) {
        func gear(_ x: Double, _ y: Double, _ r: Double, _ color: PictureColor, _ speed: Double) {
            o.group([.move(x, y), .rotate(f1((spin * speed).truncatingRemainder(dividingBy: 360)), 0, 0)]) {
                for i in 0..<8 { $0.rec(-2.3, -r - 3, 4.6, 6, color, 1.2, .rotate(Double(i) * 45, 0, 0)) }
                $0.cir(0, 0, r, color)
                $0.cir(0, 0, r * 0.66, "#000", op: 0.1)
                $0.cir(0, 0, r * 0.28, q("#fff4dc"))
            }
        }
        let wood = q("#b07d4c"), down = PictureTransform.move(0, 8)
        for (x, y, h) in [(20.0, 58.0, 64.0), (78, 68, 54), (158, 82, 40), (242, 90, 32), (304, 118, 5)] { o.rec(x - 2.5, y, 5, h, wood, 1) }
        gear(48, 98, 13, q("#e0b13c"), 1)
        gear(72, 106, 8.5, q("#4fa3a0"), -1.5)
        gear(190, 109, 9.5, q("#e0785a"), -1.3)
        o.ln("M17 50L76 62", q("#e0533f"), 5.5, down)
        o.ln("M17 48.6L76 60.6", "#fff", 1.2, op: 0.35, down)
        for x in [100.0, 128] {
            let d = isMoving && abs(ball.x - x) < 5 ? 4.0 : 0
            o.rec(x - 12, 91 + d, 24, 5, q("#3f86c4"), 2.5)
            o.ln("M\(x - 7) \(97 + d)l4 5l-4 5l4 5l-4 4M\(x + 7) \(97 + d)l-4 5l4 5l-4 5l4 4", q("#8fa3b0"), 2)
            o.rec(x - 11, 115, 22, 6, wood, 1.5)
        }
        let track = "M" + Self.runs[2].map { "\(f1($0.x)) \(f1($0.y))" }.joined(separator: "L")
        o.ln(track, q("#ee9a34"), 5.5, down)
        o.ln(track, "#fff", 1.1, op: 0.35, .move(0, 6.6))
        let steps: [(Double, Double, PictureColor)] = [(242, 84, "#9b86e0"), (258, 92, "#8570d2"), (274, 100, "#705bc0")]
        for (x, y, color) in steps {
            o.rec(x - 1, y + 8, 17, 113 - y, q(color), 1.5)
            o.rec(x - 1, y + 8, 17, 2.4, "#fff", 1, op: 0.35)
        }
        o.ln("M291 108L328 113", q("#2f9e93"), 5.5, down)
        o.rec(336, 58, 3.6, 62, wood, 1)
    }

    private func bellAndLamp(_ o: inout PictureLayer, isOff: Bool, hot: Double, q: (PictureColor, Double) -> PictureColor) {
        let age = minutesSinceDone, ring = isOff && age < 30 ? wave(12) * 18 * (1 - age / 30) : hot * wave(16) * 10
        o.group([.move(337.8, 66), .rotate(f1(ring), 0, 0)]) {
            $0.pa("M-11 20Q-11 0 0 0Q11 0 11 20Z", q("#f5c542", 0.7))
            $0.line("M-7 17Q-7 4 -1 3", "#fff", 1.6, op: 0.6)
            $0.rec(-12.5, 18, 25, 3.6, q("#d99f22", 0.7), 1.8)
            $0.cir(0, 23.6, 3, q("#a9764a", 1))
        }
        if abs(ring) > 5 { o.ln("M319 66q-4 9 0 18M312 62q-6 13 0 26", q("#d99f22", 1), 1.8) }
        o.rec(299, 38, 2, 8, q("#7b5b3e", 1))
        o.pa("M286 60L293 45H307L314 60Z", isOff ? q("#5a6078", 1) : "#ffd45a")
        o.rec(285, 59, 30, 2.6, isOff ? q("#444a62", 1) : "#f0b52e", 1.3)
        if !isOff {
            o.cir(300, 62, 3.6, "#fff6cf")
            o.pa("M286 62L262 120H338L314 62Z", "#ffe9a6", op: 0.08 + night * 0.16)
        }
    }
}
