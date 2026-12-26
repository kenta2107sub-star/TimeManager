import SwiftUI

/// 「絵日記帳」デザインの操作系部品群（Haptics等アプリ専用の依存を含むため、
/// 見た目のみの部品（DayPhase・SkyScene・TapedPicture・OathMark）はJournalVisuals.swiftに分離した
/// （TimeManagerWidgetターゲットと共有するため）。
/// モーションはOSの「視差効果を減らす」設定（accessibilityReduceMotion）に従って抑制する。

// MARK: - スタート/ストップボタン（SCR-03。2026-07-30、完了状態を「済」印から遅れ状況バッジへ変更）

/// 未着手＝「スタート」・進行中＝「ストップ」・完了＝遅れ状況バッジ（「遅れなし」／「n分の遅れ」）の
/// 3状態を表示する。
///
/// 2026-07-30（ユーザー要望）：完了状態の表示だった朱の「済」印スタンプ（弾け演出込み）を廃止し、
/// 一目で遅れの有無が分かるバッジに置き換えた。旧`SealBurstView`（見た目のみの部品）は
/// この変更で完全に不要になったため削除した。
/// 完了バッジは確認後に同じ対象の計測をやり直す。
struct StartStopButton: View {
    let status: RecordStatus
    /// 完了時に表示する遅れ状況（`HomeViewModel.delayText(for:)`）。「遅れなし」または「n分の遅れ」
    let delayText: String?
    let onStart: () -> Void
    let onStop: () -> Void
    var scheduleTitle: String = ""
    var bandColorHex: String = "#FFFFFF"
    @State private var isShowingRestartConfirmation = false
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        Group {
            switch status {
            case .notStarted:
                Button {
                    Haptics.impact(.medium)
                    onStart()
                } label: {
                    Label("開始", systemImage: "play.fill")
                        .font(.appFont(.caption2, weight: .bold))
                        .foregroundStyle(Color.readableTextColor(onHex: bandColorHex))
                        .frame(minWidth: 64, minHeight: 44)
                        .overlay { RoundedRectangle(cornerRadius: 7).stroke(Color.readableTextColor(onHex: bandColorHex), lineWidth: 1) }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(scheduleTitle)、開始")
            case .inProgress:
                pillButton(title: "ストップ", background: Color.appLeafDeep) {
                    Haptics.impact(.medium)
                    onStop()
                }
            case .done:
                Button { isShowingRestartConfirmation = true } label: { delayBadge }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(scheduleTitle)、\(delayText ?? "完了")、実績を記録し直す")
            }
        }
        .alert("実績を記録し直しますか？", isPresented: $isShowingRestartConfirmation) {
            Button("キャンセル", role: .cancel) {}
            Button("はい", action: onStart)
        } message: {
            Text("これまでの実際の開始・終了時刻は破棄され、今から新しく計測を始めます")
        }
    }

    private func pillButton(title: String, background: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.appFont(.caption2, weight: .bold))
                .foregroundStyle(Color.white)
                .frame(width: 64)
                .frame(minHeight: 28)
                .background(Capsule().fill(background))
                .padding(.vertical, 8)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(scheduleTitle)、\(title)")
    }

    private var delayBadge: some View {
        Text(delayText ?? "完了")
            .font(.appFont(.caption2, weight: .bold))
            .foregroundStyle(isDelayed ? Color.appDuskText : Color.appLeafText)
            .multilineTextAlignment(.center)
            .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2).fixedSize(horizontal: false, vertical: true)
            .frame(width: 64).frame(minHeight: 44)
            // 透ける地にすると、カテゴリの色によって文字が読めなくなる
            .background(Capsule().fill(Color.appCard))
            .accessibilityLabel(delayText ?? "完了")
    }

    private var isDelayed: Bool {
        delayText != nil && delayText != "遅れなし"
    }
}

// MARK: - 実施記録の詳細パネル（SCR-03。2026-07-29新規）

/// スタート後に行の下へ現れる拡張パネル。実際の開始→終了の時間帯、ストップウォッチ（進行中）、
/// キャンセル操作（進行中のみ）、実績のやり直し（完了後のみ）を表示する（FR-09）。
///
/// 2026-07-30（ユーザー要望・2回目の改訂）：完了時の遅れ状況は`StartStopButton`のバッジに
/// 一本化したため、ここで重複して表示していた「遅れなし」等のテキストは削除した。
/// 実際の開始・終了は、ラベル＋値を横に2つ並べる汎用的な「統計タイル」風の見せ方をやめ、
/// 搭乗券・発着案内板のように**1本の時間帯として`開始 → 終了`を繋げて見せる**構成に作り直した
/// （「小さく普通すぎる」という指摘への、UI/UXデザインの観点からの全面刷新）。
///
/// 2026-07-30（同日・4回目）：完了後、実績の右側にリロードアイコンを配置し、アイコンまたは
/// 「実績」表示自体をタップすると確認モーダルが出て、「はい」を選ぶとその場で実績を破棄して
/// 再計測を開始する「実績のやり直し」を追加した（旧FR-09 Step7「完了済みバッジのタップで
/// 未着手に戻す」操作を置き換え。ユーザー要望で導線を1箇所に統一した）。
struct RecordDetailPanel: View {
    let status: RecordStatus
    let actualStartAt: Date?
    let actualEndAt: Date?
    let scheduledEndDate: Date?
    let onCancel: () -> Void
    /// 実績のやり直し確定時（FR-09新Step7）。`FirestoreService.startRecord`をそのまま再利用し、
    /// 完了済みのactualStartAt/actualEndAtを破棄して新しい計測を開始する（`HomeViewModel.startRecord`）
    let onRestart: () -> Void

    @State private var isShowingRestartConfirmation = false

    private var isDone: Bool { status == .done }

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        return formatter
    }()

    var body: some View {
        VStack(spacing: 8) {
            // 2026-07-30改訂（3回目）：固定の左パディング（70pt）で配置していたため、行の
            // 右側に大きな余白ができてバランスが悪く見えるとの指摘があった。行全体の幅の中で
            // 中央揃えになるよう`.frame(maxWidth: .infinity)`で明示的に幅いっぱいに広げた
            // （5回目：「実績」ラベルを上段の独立行から開始時刻の左側へ、時刻と同じ行に統合した）
            HStack(spacing: 8) {
                Text("実績")
                    .font(.appFont(.caption2, weight: .bold))
                    .tracking(1.5)
                    .foregroundStyle(Color.appInkMuted)

                timeValue(actualStartAt)
                Image(systemName: "arrow.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.appInkFaint)
                timeValue(actualEndAt)

                // 2026-07-30追加：完了後のみ表示するリロードアイコン（視覚的な手がかり。
                // 実際のタップ判定は下の.onTapGestureでブロック全体に対して行う）
                if isDone {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color.appInkMuted)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
            .onTapGesture {
                guard isDone else { return }
                Haptics.impact(.light)
                isShowingRestartConfirmation = true
            }
            .accessibilityAddTraits(isDone ? .isButton : [])
            .accessibilityLabel(isDone ? "実績を記録し直す" : "")

            if status == .inProgress, let actualStartAt {
                HStack(spacing: 12) {
                    TimelineView(.periodic(from: actualStartAt, by: 1)) { context in
                        let elapsed = context.date.timeIntervalSince(actualStartAt)
                        let isOverdue = scheduledEndDate.map { context.date >= $0 } ?? false
                        Text("⏱ \(Self.formatElapsed(elapsed))（経過中）")
                            .font(.appFont(.footnote, weight: .bold).monospacedDigit())
                            .foregroundStyle(isOverdue ? Color.appDuskText : Color.appInkMuted)
                    }
                    Spacer()
                    Button("キャンセル", action: onCancel)
                        .font(.appFont(.footnote, weight: .regular))
                        .foregroundStyle(Color.appInkMuted)
                        .frame(minHeight: 44)
                }
            }
        }
        .padding(.top, 8)
        .alert("実績を記録し直しますか？", isPresented: $isShowingRestartConfirmation) {
            Button("キャンセル", role: .cancel) {}
            Button("はい", action: onRestart)
        } message: {
            Text("これまでの実際の開始・終了時刻は破棄され、今から新しく計測を始めます")
        }
    }

    /// 2026-07-30改訂（2回目）：大きく太い等幅数字の単独表示に変更（旧`timeLabel`を置換）
    private func timeValue(_ date: Date?) -> some View {
        Text(date.map { Self.timeFormatter.string(from: $0) } ?? "--:--")
            .font(.appFont(.title2, weight: .bold).monospacedDigit())
            .foregroundStyle(Color.appInk)
    }

    private static func formatElapsed(_ interval: TimeInterval) -> String {
        let total = max(0, Int(interval))
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let seconds = total % 60
        return String(format: "%02d:%02d:%02d", hours, minutes, seconds)
    }
}

// MARK: - 下線タブ切替（SCR-04・SCR-05・SCR-06で共用）

/// 墨と朱の下線で選択を示すタブ切替。セグメントコントロールの代替（2〜3件の排他選択に使う）。
struct InkTabSwitcher<T: Hashable>: View {
    let options: [(value: T, label: String)]
    @Binding var selection: T
    /// trueの場合、各項目を画面幅いっぱいに均等配置する（2026-07-22追加。SCR-04の「繰り返し」が
    /// 小さく左に寄って見えるとの指摘を受けての改善。デフォルトはfalseでSCR-10の期間切替
    /// （週次／月次）など既存の見た目を変えない）。
    /// 2026-08-04修正：この均等配置と同時に文字サイズも`.title3`へ拡大していたが、画面内の他の
    /// トグル見出し（`.body`）だけ浮いて見えるとの指摘を受け、文字サイズは配置に関わらず常に
    /// `.body`に統一した（均等配置は「幅」だけを制御する）
    var distributeEvenly: Bool = false

    @Namespace private var namespace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: distributeEvenly ? 0 : 24) {
            ForEach(options, id: \.value) { option in
                let isSelected = selection == option.value
                Button {
                    Haptics.impact()
                    withAnimation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.8)) {
                        selection = option.value
                    }
                } label: {
                    VStack(spacing: 5) {
                        Text(option.label)
                            .font(.appFont(.body, weight: isSelected ? .bold : .regular))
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
