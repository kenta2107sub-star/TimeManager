import Foundation

extension PicturePainter {
    /// 火：窓辺の猫。いまの約束と同じことを、先に始めて待っている。壁の時計は本物の時刻
    func cat() -> PictureLayer {
        let current = stations.first { $0.state == .waiting || $0.state == .doing }, w = waiting, lv = w.map(level) ?? 0
        // 早朝は眠っている。待たせている約束があれば起きる
        let isAsleep = isResting || (t < 415 && w == nil && !stations.contains(where: \.isIn)), pet = poke(2.2)
        let dark = isResting ? 1 : isAsleep ? night : night * 0.32, hasLamp = night > 0.35 && !isAsleep
        func q(_ color: PictureColor, _ k: Double = 1) -> PictureColor {
            color.lit(by: PictureColor(stringLiteral: "#ffffff").mixed(with: "#5a5fa8", min(1, dark * k)))
        }
        var o = PictureLayer()
        room(&o, q: { q($0) }, hasLamp: hasLamp, isAsleep: isAsleep)
        let C = q("#ee9a46", 0.75), D = q("#c26c2b", 0.75), W = q("#fff4e2", 0.75), breath = wave(1.6) * 0.9

        if isAsleep {
            sleepingCat(&o, C: C, D: D, W: W, breath: breath, q: { q($0) })
            zzz(&o, 232, 58)
            if pet != 0 { for i in 0..<3 { o.heart(224 + Double(i) * 11, 60 - (1 - pet) * 22 - Double(i) * 4, 1.3, op: pet) } }
            party(&o, 246, 62)
            return o
        }

        let mimic = current?.promise.mimic, isExercise = mimic == .exercise
        let hop = isExercise && w == nil ? -abs(wave(5)) * 13 : 0
        o.group([.move(258, f1(98 + hop))]) {
            sittingCat(&$0, C: C, D: D, W: W, breath: breath, level: lv, isWaiting: w != nil, isBusy: current != nil, pet: pet)
            if mimic == .reading || mimic == .study {
                $0.pa("M-21 -25L0 -20L21 -25V-8L0 -3L-21 -8Z", q(mimic == .reading ? "#3f86c4" : "#2e8b84", 0.6))
                $0.pa("M-18 -24.4L0 -20V-5L-18 -9.4Z", q("#fff", 0.6))
                $0.pa("M18 -24.4L0 -20V-5L18 -9.4Z", q("#eef2f0", 0.6))
                $0.ln("M-14 -19l10 2.4M-14 -15.4l10 2.4M14 -19l-10 2.4M14 -15.4l-10 2.4", "#9fb0a8", 1.2)
            }
            if mimic == .brushing {
                $0.rec(-7, -26, 14, 14, q("#8fd0f0", 0.5), 3)
                $0.rec(-7, -22, 14, 3, "#fff", 0, op: 0.6)
                $0.group([.rotate(f1(wave(9) * (w != nil ? 1.5 : 10)), 0, -28)]) {
                    $0.ln("M3 -22L12 -44", "#fff", 3.2)
                    $0.rec(8.5, -50, 8.5, 6, "#45a7dd", 1.5)
                }
                if w == nil {
                    for i in 0..<4 {
                        let rise = (seconds * 9 + Double(i) * 7).truncatingRemainder(dividingBy: 22)
                        $0.cir(-5 + Double(i) * 4 + wave(2, i), -40 - rise, 1.6 + Double(i % 2), "#fff", op: 0.75)
                    }
                }
                $0.pa("M-29 -33q5 -3 11 0v19q-6 -3 -11 0z", "#ff9fb0")
            }
        }
        if isExercise {
            o.group([.move(214, f1(91 - abs(wave(5, 1)) * 11))]) {
                $0.cir(0, 0, 7.5, q("#e0533f"))
                $0.ln("M-7 -1.5Q0 3 7 -1.5M0 -7.5Q3 0 0 7.5", "#fff", 1.2)
            }
        }
        if pet != 0 { for i in 0..<3 { o.heart(240 + Double(i) * 16, 34 - (1 - pet) * 14 + Double(i % 2) * 6, 1.5, op: pet) } }
        if let w = waitingToTell {
            let minutes = minutesWaited(w)
            o.label(182, 77, minutes < 1 ? "いっしょにやろう" : lv == 2 ? "ねむい… \(minutes)分" : "待ってるよ \(minutes)分")
        }
        return o
    }

    private func room(_ o: inout PictureLayer, q: (PictureColor) -> PictureColor, hasLamp: Bool, isAsleep: Bool) {
        o.rec(0, 0, 350, 130, paint: .vertical(q("#fbe9cd"), q("#f1d3ab")))
        for i in 0..<12 { o.rec(Double(i) * 32 + 8, 0, 2, 100, q("#f6dcb6")) }
        let frame = q("#8a5d3b")
        o.rec(17, 8, 104, 84, frame, 2)
        var view = PictureLayer()
        heaven(&view)
        clouds(&view)
        shooting(&view)
        view.pa("M0 104Q90 74 180 100T350 94V130H0Z", nt("#6da26b"))
        for a in [80.0, 120, 170, 240, 290, 330] {
            view.rec(a, 92, 12, 14, nt("#c9d3dc"))
            if night > 0.3 { view.rec(a + 3, 95, 4, 4, "#ffe08a") }
        }
        o.add(PictureNode(shape: .window(x: 21, y: 12, width: 96, height: 76, viewX: night > 0.4 ? 205 : 60, viewWidth: 164, viewHeight: 130, view.nodes)))
        o.rec(67.4, 12, 3.2, 76, frame)
        o.rec(21, 47, 96, 3.2, frame)
        if night > 0.6 { o.pa("M21 88L117 88L176 130H52Z", "#cfd8ff", op: isAsleep ? 0.16 : 0.06) }

        let sway = wave(0.8)
        o.pa("M8 2H38Q\(f1(30 + sway * 2)) 54 22 96H8Z", q("#d8574a"))
        o.pa("M130 2H100Q\(f1(108 - sway * 2)) 54 116 96H130Z", q("#d8574a"))
        o.ln("M18 4Q\(f1(16 + sway)) 50 14 94M27 4Q\(f1(24 + sway)) 50 18 94M120 4Q122 50 124 94M111 4Q115 50 120 94", q("#b23f35"), 1.4)
        o.rec(4, 0, 130, 4, q("#6b4a35"), 2)

        o.cir(160, 60, 15.5, frame)
        o.cir(160, 60, 13, q("#fffaf0"))
        for a in [0.0, 90, 180, 270] { o.rec(159.3, 49, 1.4, 3, frame, 0, .rotate(a, 160, 60)) }
        let clock = input.wallTime ?? t
        o.ln("M160 60V52.5", q("#33383d"), 2.2, .rotate(f1((clock / 60).truncatingRemainder(dividingBy: 12) * 30), 160, 60))
        o.ln("M160 60V49.5", q("#33383d"), 1.5, .rotate(f1(clock.truncatingRemainder(dividingBy: 60) * 6), 160, 60))
        o.cir(160, 60, 1.6, "#d8574a")

        o.rec(0, 96, 350, 7, q("#a9764a"))
        o.rec(0, 103, 350, 27, q("#d9b081"))
        for i in 0..<5 { o.ln("M\(i * 84 - 20) 130L\(i * 84 + 4) 103", q("#c79a69"), 1.2) }
        o.rec(186, 80, 5, 16, q("#d8574a"), 1)
        o.rec(191.5, 77, 6, 19, q("#3f86c4"), 1)
        o.rec(198, 82, 4, 14, q("#e0a63a"), 1)
        o.rec(138, 87, 11, 9, q("#c96a3f"), 1.5)
        for (a, b) in [(-6.0, 9.0), (-1, 14), (5, 10)] { o.ln("M143.5 87q\(a / 2) \(-b / 2) \(a + wave(1, a)) \(-b)", q("#4f9a5e"), 3) }

        o.rec(325, 60, 3, 36, q("#6b4a35"))
        o.rec(317, 93, 19, 3.4, q("#6b4a35"), 1.5)
        if hasLamp { o.glow(326, 58, 66, 0.9) }
        o.pa("M311 61L318 40H335L342 61Z", hasLamp ? "#ffdf8a" : q("#e8b04b"))
        if hasLamp { o.pa("M311 61L292 96H350V64L342 61Z", "#ffe9a6", op: 0.22) }
    }

    private func sleepingCat(_ o: inout PictureLayer, C: PictureColor, D: PictureColor, W: PictureColor, breath br: Double,
                             q: (PictureColor) -> PictureColor) {
        let E: PictureColor = "#2b1a10"
        o.group([.move(246, 98)]) {
            $0.ell(0, -2, 50, 7, q("#5f4bb0"))
            $0.ell(0, -5, 46, 7, q("#8a75d8"))
            $0.pa("M-33 -6C-38 \(f1(-30 - br)) -8 \(f1(-40 - br)) 10 \(f1(-36 - br))C33 \(f1(-32 - br)) 38 -16 33 -6Z", C)
            $0.ln("M2 -35l3 6M10 -35l2 6M18 -32l1 6", D, 2.6)
            $0.pa("M-2 -7C2 \(f1(-26 - br)) 20 \(f1(-30 - br)) 36 -8Z", q("#5fa8d8"))
            $0.ln("M2 -10Q14 \(f1(-24 - br)) 33 -10", q("#e6f4ff"), 2)
            $0.ln("M31 -8C40 -3 14 0 -10 -5", D, 7)
            $0.cir(-20, -16, 13.5, C)
            $0.pa("M-31 -22L-30 -36L-19 -29Z", C)
            $0.pa("M-17 -28L-8 -35L-8 -21Z", C)
            $0.ell(-22, -11, 7, 5, W)
            $0.ln("M-28 -16q3 3 6 0M-18 -16q3 3 6 0", E, 1.6)
            $0.pa("M-22.6 -12.6h3.4l-1.7 2.2z", "#d8606a")
            $0.cir(-29, -11, 2.4, "#ff9f8a", op: 0.5)
        }
    }

    private func sittingCat(_ o: inout PictureLayer, C: PictureColor, D: PictureColor, W: PictureColor, breath br: Double,
                            level lv: Int, isWaiting: Bool, isBusy: Bool, pet: Double) {
        let E: PictureColor = "#2b1a10"
        let sway = wave([2, 4, 7][lv]) * [5, 8, 11][lv], tilt = isWaiting && lv >= 1 ? wave(1.1) * 7 : 0
        let isYawning = isWaiting && lv == 2 && sin(seconds * 0.9) > 0.55
        let isShut = isYawning || pet > 0.1 || (!input.isStill && (input.seconds * 1000).truncatingRemainder(dividingBy: 3700) < 140)
        let look = !isWaiting && isBusy ? 1.6 : 0
        o.ell(0, 0, 27, 4, "#000", op: 0.13)
        o.ln("M18 -6C38 -4 \(f1(44 + sway)) -22 \(f1(34 + sway)) -38", C, 7.5)
        o.ln("M\(f1(38 + sway * 0.9)) -30L\(f1(34 + sway)) -38", D, 7.5)
        o.pa("M-22 0C-25 -29 -14 \(f1(-46 - br)) 0 \(f1(-46 - br))C14 \(f1(-46 - br)) 25 -29 22 0Z", C)
        o.pa("M10 -40C22 -30 24 -14 22 0H12C16 -14 16 -28 10 -40Z", D, op: 0.28)
        o.pa("M-10 0C-12 -18 -7 -28 0 -28C7 -28 12 -18 10 0Z", W)
        o.ln("M-18 -26l7 2M-19 -19l7 1M18 -26l-7 2M19 -19l-7 1", D, 2.6)
        o.rec(-16, -6, 13, 6.5, W, 3.2)
        o.rec(3, -6, 13, 6.5, W, 3.2)
        o.ln("M-12 -2v2M-8 -2v2M7 -2v2M11 -2v2", D, 0.9)
        o.group([.move(0, f1(-br)), .rotate(f1(tilt), 0, -42)]) {
            $0.pa("M-19 -56L-18 -78L-3 -67Z", C)
            $0.pa("M19 -56L18 -78L3 -67Z", C)
            $0.pa("M-15.5 -62L-15 -72L-7 -66Z", "#ffb7a5")
            $0.pa("M15.5 -62L15 -72L7 -66Z", "#ffb7a5")
            $0.ell(0, -52, 21, 17.5, C)
            $0.ell(0, -45.5, 11, 8, W)
            $0.ln("M-4 -69v6M0 -70v7M4 -69v6", D, 2.2)
            $0.ln("M-20 -52l-5 -1M20 -52l5 -1", D, 2.2)
            if isShut {
                $0.ln("M-13 -53q3.5 -3.4 7 0M6 -53q3.5 -3.4 7 0", E, 1.9)
            } else {
                for a in [-9.0, 9] {
                    $0.cir(a, -53 + look, isWaiting ? 4.6 : 3.8, E)
                    $0.cir(a + 1.3, -54.6 + look, 1.5, "#fff")
                }
            }
            $0.cir(-14.5, -46, 3, "#ff9f8a", op: 0.55)
            $0.cir(14.5, -46, 3, "#ff9f8a", op: 0.55)
            $0.pa("M-2.3 -49h4.6L0 -46Z", "#d8606a")
            if isYawning {
                $0.ell(0, -41, 4, 5, "#8a2f3a")
                $0.ell(0, -38.6, 2.6, 2, "#ff9aa5")
            } else {
                $0.ln("M-3.6 -43.6q1.8 1.8 3.6 0q1.8 1.8 3.6 0", E, 1.3)
            }
            $0.ln("M-13 -46l-12 -1.6M-13 -43.4l-11 2M13 -46l12 -1.6M13 -43.4l11 2", W, 0.9)
        }
    }
}
