import SwiftUI

/// 「絵日記帳」デザインの操作系部品群（Haptics等アプリ専用の依存を含むため、
/// 見た目のみの部品（DayPhase・SkyScene・TapedPicture・OathMark）はJournalVisuals.swiftに分離した
/// （TimeManagerWidgetターゲットと共有するため）。
/// モーションはOSの「視差効果を減らす」設定（accessibilityReduceMotion）に従って抑制する。

// MARK: - 朱筆先生

/// AIコメント（朱書き）に添える小さなマスコットの顔。丸眼鏡の先生。
/// ときどきまばたきをし、ゆっくり小首をかしげる。
struct SenseiFace: View {
    var size: CGFloat = 28

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if reduceMotion {
                face(isBlinking: false)
            } else {
                TimelineView(.animation(minimumInterval: 1.0 / 20.0)) { timeline in
                    let t = timeline.date.timeIntervalSinceReferenceDate
                    let isBlinking = t.truncatingRemainder(dividingBy: 3.4) < 0.16
                    face(isBlinking: isBlinking)
                        .rotationEffect(.degrees(sin(t * 0.8) * 2.5))
                }
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    private func face(isBlinking: Bool) -> some View {
        Canvas { context, canvasSize in
            let w = canvasSize.width
            let h = canvasSize.height
            let stroke = StrokeStyle(lineWidth: w * 0.06, lineCap: .round)

            // 輪郭
            let faceRect = CGRect(x: w * 0.08, y: h * 0.1, width: w * 0.84, height: h * 0.84)
            context.stroke(Path(ellipseIn: faceRect), with: .color(.appLeaf), style: stroke)

            // ちょんまげ筆
            var tuft = Path()
            tuft.move(to: CGPoint(x: w * 0.5, y: h * 0.12))
            tuft.addQuadCurve(to: CGPoint(x: w * 0.62, y: h * 0.0), control: CGPoint(x: w * 0.6, y: h * 0.08))
            context.stroke(tuft, with: .color(.appLeaf), style: stroke)

            // 丸眼鏡
            let lens: CGFloat = w * 0.2
            let leftLens = CGRect(x: w * 0.2, y: h * 0.36, width: lens, height: lens)
            let rightLens = CGRect(x: w * 0.6, y: h * 0.36, width: lens, height: lens)
            context.stroke(Path(ellipseIn: leftLens), with: .color(.appLeaf), style: stroke)
            context.stroke(Path(ellipseIn: rightLens), with: .color(.appLeaf), style: stroke)
            var bridge = Path()
            bridge.move(to: CGPoint(x: w * 0.4, y: h * 0.45))
            bridge.addLine(to: CGPoint(x: w * 0.6, y: h * 0.45))
            context.stroke(bridge, with: .color(.appLeaf), style: stroke)

            // 目（まばたき中は横線になる）
            if isBlinking {
                for lensRect in [leftLens, rightLens] {
                    var closedEye = Path()
                    closedEye.move(to: CGPoint(x: lensRect.midX - w * 0.045, y: lensRect.midY))
                    closedEye.addLine(to: CGPoint(x: lensRect.midX + w * 0.045, y: lensRect.midY))
                    context.stroke(closedEye, with: .color(.appLeaf), style: stroke)
                }
            } else {
                let eye: CGFloat = w * 0.05
                for lensRect in [leftLens, rightLens] {
                    context.fill(
                        Path(ellipseIn: CGRect(
                            x: lensRect.midX - eye / 2, y: lensRect.midY - eye / 2,
                            width: eye, height: eye
                        )),
                        with: .color(.appLeaf)
                    )
                }
            }

            // 口元
            var smile = Path()
            smile.move(to: CGPoint(x: w * 0.38, y: h * 0.72))
            smile.addQuadCurve(to: CGPoint(x: w * 0.62, y: h * 0.72), control: CGPoint(x: w * 0.5, y: h * 0.82))
            context.stroke(smile, with: .color(.appLeaf), style: stroke)
        }
    }
}

// MARK: - 朱印スタンプ（SCR-03・SCR-08で共用）

/// 朱印スタンプ。未実施は点線の空印影、実施済みは朱の「済」印。
/// 捺した瞬間、朱の波紋＋色とりどりの粒がぱっと弾ける（FR-09の完了トグルの代替表現）。
/// 2026-07-24デザイン刷新：画面全体は緑基調へ移したが、この「済」印だけは朱（`appSeal`）を残す。
/// 達成した瞬間にだけ朱が現れることで「捺した」実感を保つ。印面は`.raisedSurface()`相当の立体とし、
/// 押している間は沈み込む。
struct SealStampButton: View {
    let isDone: Bool
    var size: CGFloat = 40
    let onToggle: () -> Void

    @State private var burstProgress: Double = 0
    @State private var isPressed = false

    var body: some View {
        Button {
            Haptics.impact(.medium)
            onToggle()
        } label: {
            ZStack {
                Circle()
                    .stroke(Color.appSeal.opacity(burstOpacity * 0.8), lineWidth: 1.5)
                    .scaleEffect(0.6 + 0.8 * burstProgress)

                ForEach(0..<6, id: \.self) { i in
                    Circle()
                        .fill(DesignTokens.playfulPalette[i % DesignTokens.playfulPalette.count])
                        .frame(width: size * 0.125, height: size * 0.125)
                        .offset(
                            x: cos(Double(i) * .pi / 3 + 0.4) * burstRadius,
                            y: sin(Double(i) * .pi / 3 + 0.4) * burstRadius
                        )
                        .opacity(burstOpacity)
                }

                Circle()
                    .stroke(style: StrokeStyle(lineWidth: 1.2, dash: [3, 3.5]))
                    .foregroundStyle(Color.appInkFaint)

                if isDone {
                    ZStack {
                        Circle()
                            .fill(
                                LinearGradient(
                                    colors: [Color.appSeal, Color.appSeal.opacity(0.82)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                        // 印面の上端に入る淡いハイライト（陶器のような立体感）
                        Circle()
                            .strokeBorder(Color.white.opacity(0.28), lineWidth: 1)
                        Text("済")
                            .font(.appFont(.callout, weight: .bold))
                            .foregroundStyle(Color.white)
                    }
                    .rotationEffect(.degrees(-8))
                    .shadow(
                        color: Color.appShadowTint.opacity(isPressed ? 0.12 : 0.3),
                        radius: isPressed ? 3 : DesignTokens.shadowSoftRadius,
                        y: isPressed ? 1 : DesignTokens.shadowSoftOffsetY
                    )
                    .transition(.scale(scale: 1.6).combined(with: .opacity))
                }
            }
            .frame(width: size, height: size)
            .contentShape(Circle())
            .scaleEffect(isPressed ? 0.92 : 1)
            .animation(.easeOut(duration: DesignTokens.motionDuration), value: isPressed)
        }
        .buttonStyle(.plain)
        .simultaneousGesture(
            DragGesture(minimumDistance: 0)
                .onChanged { _ in isPressed = true }
                .onEnded { _ in isPressed = false }
        )
        .onChange(of: isDone) { newValue in
            guard newValue else { return }
            burstProgress = 0
            withAnimation(.easeOut(duration: 0.55)) {
                burstProgress = 1
            }
        }
        .accessibilityLabel(isDone ? "実施済み" : "未実施")
        .accessibilityHint("タップで実施状態を切り替え")
    }

    private var burstRadius: CGFloat {
        size * 0.25 + size * 0.5 * burstProgress
    }

    private var burstOpacity: Double {
        burstProgress == 0 ? 0 : 1 - burstProgress
    }
}

// MARK: - 下線タブ切替（SCR-04・SCR-05・SCR-06で共用）

/// 墨と朱の下線で選択を示すタブ切替。セグメントコントロールの代替（2〜3件の排他選択に使う）。
struct InkTabSwitcher<T: Hashable>: View {
    let options: [(value: T, label: String)]
    @Binding var selection: T
    /// trueの場合、各項目を画面幅いっぱいに均等配置し文字も大きくする（2026-07-22追加。
    /// SCR-04の「繰り返し」が小さく左に寄って見えるとの指摘を受けての改善。デフォルトはfalseで
    /// SCR-06の期間切替（週次／月次）など既存の見た目を変えない）
    var distributeEvenly: Bool = false

    @Namespace private var namespace

    var body: some View {
        HStack(spacing: distributeEvenly ? 0 : 24) {
            ForEach(options, id: \.value) { option in
                let isSelected = selection == option.value
                Button {
                    Haptics.impact()
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
                        selection = option.value
                    }
                } label: {
                    VStack(spacing: 5) {
                        Text(option.label)
                            .font(.appFont(distributeEvenly ? .title3 : .body, weight: isSelected ? .bold : .regular))
                            .foregroundStyle(isSelected ? Color.appInk : Color.appInkMuted)
                        Group {
                            if isSelected {
                                InkRule()
                                    .stroke(
                                        LinearGradient(
                                            colors: [.appLeaf, .appLeafDeep],
                                            startPoint: .leading,
                                            endPoint: .trailing
                                        ),
                                        style: StrokeStyle(lineWidth: 2.5, lineCap: .round)
                                    )
                                    .matchedGeometryEffect(id: "underline", in: namespace)
                            } else {
                                Color.clear
                            }
                        }
                        .frame(width: distributeEvenly ? nil : 44, height: 4)
                        .frame(maxWidth: distributeEvenly ? .infinity : nil)
                    }
                    .frame(maxWidth: distributeEvenly ? .infinity : nil)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
    }
}

/// 下線のみのテキストフィールド（角丸カードのボーダーレス版）。日記に書き込む筆致をイメージする。
struct InkUnderlineTextFieldStyle: TextFieldStyle {
    func _body(configuration: TextField<Self._Label>) -> some View {
        VStack(spacing: 4) {
            configuration
                .font(.appFont(.body, weight: .regular))
                .foregroundStyle(Color.appInk)
            InkRule()
                .stroke(Color.appInkFaint, style: StrokeStyle(lineWidth: 1, lineCap: .round))
                .frame(height: 3)
        }
    }
}

#Preview("朱筆先生") {
    SenseiFace(size: 48)
        .padding(24)
        .background(Color.appPaper)
}
