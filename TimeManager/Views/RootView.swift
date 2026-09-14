import SwiftUI

/// SCR-01〜SCR-03の画面遷移図に沿った起動時ルーティング（FR-01）。
/// 起動時に既存セッションを確認し、ログイン済みならログイン画面を経由せず遷移する（FR-01 Step1）。
/// 初回ログイン時のみオンボーディング（SCR-02）を経由する（FR-01 Step4／FR-02）。
struct RootView: View {
    @StateObject private var authViewModel = AuthViewModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        Group {
            if !authViewModel.isSignedIn {
                LoginView(viewModel: authViewModel)
            } else if authViewModel.isNewUser && !authViewModel.didCompleteOnboarding {
                OnboardingView(onFinish: { authViewModel.didCompleteOnboarding = true })
            } else {
                MainTabView()
            }
        }
        .environmentObject(authViewModel)
        .onAppear {
            authViewModel.checkExistingSession()
            // scenePhaseのonChangeはアプリの初回起動時には発火しない（値の「変化」がないため。
            // FR-22の「今日の残り」が起動直後に反映されない不具合で2026-07-29に発見）。
            // 同じ理由でFR-19共通ルール#7の通知再スケジューリングとFR-20のウィジェット更新も
            // コールドスタート時は次のフォアグラウンド復帰まで行われていなかったため、2026-07-30の
            // コードレビューで発見・onAppearにも複製した（副作用は冪等なため重複呼び出しは無害）
            if authViewModel.isSignedIn {
                onForegroundActive()
            }
        }
        .onChange(of: scenePhase) { newPhase in
            guard newPhase == .active, authViewModel.isSignedIn else { return }
            onForegroundActive()
        }
    }

    /// アプリがフォアグラウンドで有効な状態になるたびに行う横断的な再計算処理。
    /// `onAppear`（コールドスタート）と`onChange(of: scenePhase)`（バックグラウンド復帰）の
    /// 両方から呼ばれる（2026-07-30：重複していた処理を共通化）
    private func onForegroundActive() {
        // FR-19共通ルール#7 トリガー③：フォアグラウンド復帰のたびに7日先までの通知範囲を延長する
        Task {
            for schedule in FirestoreService.shared.schedules {
                await NotificationService.shared.rescheduleNotifications(for: schedule)
            }
        }
        // FR-20：日付が変わっている可能性があるため、フォアグラウンド復帰のたびに
        // ウィジェットの当日データを再計算する
        WidgetDataBridge.updateTodaySchedules(FirestoreService.shared.schedules(on: Date()), records: FirestoreService.shared.records)

        // FR-20拡張（2026-08-11追加）：ウィジェット内で記録した未同期分をFirestoreへ反映する。
        // 同期後はrecordsが更新されるため、ウィジェットの表示を最新状態にするため再度書き出す
        Task {
            await WidgetRecordSyncService.reconcilePendingRecords()
            WidgetDataBridge.updateTodaySchedules(FirestoreService.shared.schedules(on: Date()), records: FirestoreService.shared.records)
        }

        recalculateScreenTimeAllowance()

        // FR-23（2026-08-01追加）：日付が変わった最初のフォアグラウンド復帰時に、遅れ時間の
        // 計算方法の下書き（draft）を今日実際に使う値（active/current）へ昇格する。
        // ScreenTimeSettingsのactiveDateKey昇格判定と同じ仕組み（同じ日のうちは何もしない）
        DelayCalculationMode.promoteIfNeeded()

        // FR-22（2026-07-30追加）：Apple側の既知の不具合（authorizationStatusが決定後も
        // notDeterminedのまま更新されないことがある。Apple Developer Forums #747915）に対応する
        // ため、フォアグラウンド復帰のたびに自己修復を試みる（過去に一度もリクエストしていない
        // ユーザーには何もしない。ScreenTimeService.refreshAuthorizationStatusIfNeeded()参照）
        Task {
            await ScreenTimeService.shared.refreshAuthorizationStatusIfNeeded()
        }

        // FR-25：日付・タイムゾーン・監視差分を照合し、現在時刻のロック状態を補正する。
        Task {
            await ScheduledLockService.shared.reconcileOnForeground()
        }

        // FR-13（2026-07-30追加。ユーザー承認済み）：Live Activityの開始・更新・終了は
        // プッシュ通知等のサーバー基盤がないため、アプリ実行中（フォアグラウンド復帰時）にしか
        // 正確な検知ができない。バックグラウンドで見逃した分の追いつき処理をここで行う
        Task {
            await LiveActivityService.shared.reconcile(
                protectedSchedulesToday: FirestoreService.shared.schedules(on: Date()).filter { $0.isProtectedTime }
            )
        }
    }

    /// FR-22 Step3：前日の遅れ合計→今日の許容時間を再計算し、Screen Time監視を登録し直す。
    private func recalculateScreenTimeAllowance() {
        guard let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: Date()) else { return }
        Task {
            await ScreenTimeService.shared.recalculateAndReschedule(
                yesterdaysProtectedSchedules: FirestoreService.shared.schedules(on: yesterday).filter { $0.isProtectedTime },
                yesterday: yesterday,
                records: FirestoreService.shared.records
            )
        }
    }
}

#Preview {
    RootView()
}
