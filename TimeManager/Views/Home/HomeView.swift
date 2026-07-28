import SwiftUI

/// SCR-03 ホーム画面（FR-04一覧・FR-09実施記録・FR-14ストリーク表示）。タブバーの起点画面。
/// デザイン：「絵日記帳」— 今の空の挿絵をマスキングテープで貼り、一日を時間帯色の糸で綴じ、
/// 果たした予定には朱印「済」を捺す（捺すと色の粒が弾ける）。
struct HomeView: View {
    @StateObject private var viewModel: HomeViewModel
    @State private var showScheduleForm = false
    @State private var pageAppeared = false
    @State private var underlineProgress: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @MainActor
    init(viewModel: HomeViewModel? = nil) {
        _viewModel = StateObject(wrappedValue: viewModel ?? HomeViewModel())
    }

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ja_JP")
        formatter.dateFormat = "M月d日 EEEE"
        return formatter
    }()

    private var currentPhase: DayPhase {
        DayPhase.from(hour: Calendar.current.component(.hour, from: Date()))
    }

    var body: some View {
        VStack(spacing: 0) {
            if viewModel.isOffline {
                banner(text: "オフラインです。復旧後に同期されます")
            }
            if viewModel.notificationPermissionDenied {
                banner(text: "通知が許可されていないため、リマインドは届きません。設定アプリから許可してください")
            }

            if viewModel.todaySchedules.isEmpty {
                emptyState
            } else {
                journal
            }
        }
        .background(Color.appPaper.ignoresSafeArea())
        .overlay(alignment: .bottom) {
            addScheduleFAB
        }
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(for: ScheduleOccurrence.self) { occurrence in
            ScheduleEditDestination(occurrence: occurrence)
        }
        .sheet(isPresented: $showScheduleForm) {
            ScheduleNewDestination {
                showScheduleForm = false
            }
        }
    }

    // MARK: - 日記帳（今日のページ）

    private var journal: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                header
                    .padding(.bottom, 20)

                // 2026-07-24デザイン刷新：1件＝1枚の白いカードにし、一日の糸はカードの左脇に通す
                VStack(spacing: 10) {
                    // 行は上から順に「日記が書き込まれる」ように時間差で現れる
                    ForEach(Array(viewModel.todaySchedules.enumerated()), id: \.element.id) { index, schedule in
                        JournalEntryRow(
                            schedule: schedule,
                            category: viewModel.category(for: schedule),
                            status: viewModel.status(for: schedule),
                            delayBadge: viewModel.delayBadge(for: schedule),
                            onToggle: { viewModel.toggleStatus(for: schedule) }
                        )
                        .softCard()
                        .opacity(pageAppeared ? 1 : 0)
                        .offset(y: pageAppeared || reduceMotion ? 0 : 14)
                        .animation(
                            reduceMotion
                                ? .easeOut(duration: 0.3).delay(0.1 + Double(index) * 0.05)
                                : .spring(response: 0.5, dampingFraction: 0.8).delay(0.2 + Double(index) * 0.07),
                            value: pageAppeared
                        )
                    }
                }
                // 一日の糸：朝焼け→昼空→夕暮れ→夜へと色が移ろう縦の糸。
                // カードの中を通すと白い面に隠れてしまうため、カードの左脇に寄せて通す
                .padding(.leading, 16)
                .background(alignment: .leading) {
                    Capsule()
                        .fill(
                            LinearGradient(
                                colors: [.appDawn, .appDay, .appDusk, .appNight],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                        .frame(width: 3)
                        .padding(.vertical, 10)
                        .offset(x: 4)
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 12)
            .padding(.bottom, 100) // 画面下部中央のFABに隠れないよう余白を確保
        }
        .onAppear {
            pageAppeared = true
            withAnimation(.easeOut(duration: 0.7).delay(0.3)) {
                underlineProgress = 1
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            // 件数表示は廃止し、日付とリングを横並びで画面中央に配置する（2026-07-22変更）
            HStack(spacing: 14) {
                Text(Self.dateFormatter.string(from: Date()))
                    .font(.appFont(.title, weight: .bold))
                    .foregroundStyle(Color.appInk)

                // 誓いの時間の達成率を円相リングで示す（誓いの時間がない日は「-」）。
                // 達成のたびに新しく描き直されるよう、値そのものをidにする
                EnsoRateView(rate: viewModel.protectedTodayRate, diameter: 56)
                    .id(viewModel.protectedTodayRate ?? -1)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(viewModel.protectedTodayRate.map { "誓いの時間の達成率\($0)パーセント" } ?? "誓いの時間はまだありません")
            }
            .frame(maxWidth: .infinity, alignment: .center)
            .padding(.top, 14)
            .padding(.bottom, 8)

            // 今の空を貼った挿絵。「済」マークが付くごとに丘に3Dの花が1輪ずつ咲いていく
            // （2026-07-22追加。2026-07-24の3D拡張・5回目で2Dの花から3D化し、`SkyScene`本体の
            // 花描画（`bloomCount`）は削除した。代わりに`IllustrationBloomOverlay`を重ねる）
            TapedPicture(tapeColor: currentPhase.shapeColor) {
                ZStack {
                    SkyScene(phase: currentPhase)
                    IllustrationBloomOverlay(
                        bloomCount: viewModel.protectedDoneCount,
                        achievementFlourishToken: viewModel.achievementFlourishToken
                    )
                }
                .frame(height: 104)
            }
            .padding(.top, 8)
            .padding(.bottom, 6)

            // 見出しの罫線は左から右へ筆が走るように引かれる
            InkRule()
                .trim(from: 0, to: underlineProgress)
                .stroke(Color.appInkFaint, style: StrokeStyle(lineWidth: 1.2, lineCap: .round))
                .frame(height: 4)
        }
    }

    /// オフラインバナー（ERR-05）・通知許可バナー（ERR-13）共通のスタイル
    private func banner(text: String) -> some View {
        Text(text)
            .font(.appFont(.footnote, weight: .regular))
            .foregroundStyle(Color.appDuskText)
            .frame(maxWidth: .infinity)
            .padding(8)
            .background(Color.appDusk.opacity(0.20))
            .overlay(alignment: .bottom) {
                Rectangle()
                    .fill(Color.appDusk.opacity(0.5))
                    .frame(height: 1)
            }
    }

    /// 画面下部中央の大きな新規追加ボタン（2026-07-22：ナビゲーションバーの小さいボタンから変更）
    private var addScheduleFAB: some View {
        Button {
            Haptics.impact()
            showScheduleForm = true
        } label: {
            Image(systemName: "plus")
                .font(.system(size: 26, weight: .semibold))
                .foregroundStyle(Color.white)
                .frame(width: 64, height: 64)
                .background(
                    Circle().fill(
                        LinearGradient(
                            colors: [.appLeaf, .appLeafDeep],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                )
                .appShadow(.raised)
        }
        .padding(.bottom, 16)
        .accessibilityLabel("新規追加")
    }

    /// 2026-07-24の3D拡張・3回目：晴れ・曇り・点線の＋マークだった2Dイラストを廃止し、
    /// ミニ3D庭（芝＋じょうろ）に置き換えた。カード全体をタップすると「予定を追加する」操作になる
    /// （FABと同じ導線）。2026-07-27：庭の上空に浮かべていた3Dの「＋」マークは撤回し、
    /// 案内文は画面上部に配置し直した（ユーザー指摘を反映）。
    private var emptyState: some View {
        VStack(spacing: DesignTokens.spacingM) {
            Text("本日の予定はまだありません。＋から追加しましょう")
                .font(.appFont(.subheadline, weight: .regular))
                .foregroundStyle(Color.appInkMuted)
                .multilineTextAlignment(.center)
                .padding(.top, 24)

            Spacer(minLength: 12)

            Button {
                Haptics.impact()
                showScheduleForm = true
            } label: {
                EmptyGardenSceneView()
                    // 2026-07-24（続報）：ユーザー指摘「もっと大きく」を受け、200×190から拡大
                    .frame(width: 280, height: 266)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("新規追加")

            Spacer(minLength: 80)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding()
    }
}

// MARK: - 日記帳の1行（時刻｜時間帯アイコン｜予定｜印影）

private struct JournalEntryRow: View {
    let schedule: Schedule
    let category: Category?
    let status: RecordStatus
    /// 済マークの左に表示する遅れ時間の状態（2026-07-24追加。`nil`なら非表示）
    let delayBadge: HomeViewModel.DelayBadge?
    let onToggle: () -> Void

    private var isDone: Bool { status == .done }
    private var phase: DayPhase { DayPhase.from(timeString: schedule.startTime) }

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .trailing, spacing: 2) {
                Text(schedule.startTime)
                    .font(.appFont(.title3).monospacedDigit())
                    .foregroundStyle(phase.textColor)
                Text(schedule.endTime)
                    .font(.appFont(.footnote, weight: .regular).monospacedDigit())
                    .foregroundStyle(Color.appInkMuted)
            }
            .frame(width: 58, alignment: .trailing)
            .opacity(isDone ? 0.55 : 1)

            // 糸の上に座る時間帯アイコン（朝焼け・昼空・夕暮れ・夜）
            Image(systemName: phase.symbolName)
                .font(.system(size: 11))
                .foregroundStyle(phase.shapeColor)
                .frame(width: 22, height: 22)
                .background(Circle().fill(Color.appPaper))
                .opacity(isDone ? 0.55 : 1)

            NavigationLink(value: ScheduleOccurrence(schedule: schedule, date: Date())) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        if schedule.isProtectedTime {
                            OathMark()
                        }
                        Text(schedule.title)
                            .font(.appFont(.title3))
                            .foregroundStyle(isDone ? Color.appInkMuted : Color.appInk)
                            .strikethrough(isDone, color: Color.appInkMuted)
                    }
                    if let category {
                        categoryTape(category)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            // 済マークは「誓いの時間」のみ（それ以外の予定は実施記録の対象外という要望）
            if schedule.isProtectedTime {
                if let delayBadge {
                    delayText(for: delayBadge)
                        .fixedSize()
                }
                SealStampButton(isDone: isDone, onToggle: onToggle)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 12)
        .animation(DesignTokens.completionAnimation, value: status)
    }

    /// 遅れ時間の表示。「12分遅れ」は数字部分だけ太字・朱色で強調し、「分遅れ」は控えめにする
    /// （2026-07-24：数字部分のみ強調してほしいとの指摘）。「早め！」は数字がないため全体を強調する
    private func delayText(for badge: HomeViewModel.DelayBadge) -> Text {
        switch badge {
        case .late(let minutes):
            return Text("\(minutes)")
                .font(.appFont(.callout, weight: .bold).monospacedDigit())
                .foregroundColor(Color.appDuskText)
            + Text("分遅れ")
                .font(.appFont(.footnote, weight: .regular))
                .foregroundColor(Color.appInkMuted)
        case .early:
            return Text(badge.text)
                .font(.appFont(.callout, weight: .bold))
                .foregroundColor(Color.appTeal)
        }
    }

    /// カテゴリ名を書いたマスキングテープの切れ端。
    private func categoryTape(_ category: Category) -> some View {
        Text(category.name)
            .font(.appFont(.caption2, weight: .regular))
            .foregroundStyle(Color.appInk)
            .padding(.horizontal, 8)
            .padding(.vertical, 2)
            .background(Color(hex: category.colorHex).opacity(0.3))
            .rotationEffect(.degrees(-1.5))
    }
}

#Preview("通常") {
    NavigationStack {
        HomeView()
    }
}

#Preview("空の状態") {
    let emptyStore = FirestoreService(schedules: [], categories: MockData.categories, records: [])
    return NavigationStack {
        HomeView(viewModel: HomeViewModel(firestoreService: emptyStore))
    }
}

#Preview("ダークモード") {
    NavigationStack {
        HomeView()
    }
    .preferredColorScheme(.dark)
}
