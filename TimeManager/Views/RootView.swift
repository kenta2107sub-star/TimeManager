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
                    .modifier(OperationBannerHost())
            }
        }
        .environmentObject(authViewModel)
        // ウィジェットとロック画面のリンク。起動直後はタブの画面がまだ無いので、ここで受けて渡す（FR-30）
        .onOpenURL { url in
            if let request = StartRequest(url: url) { NotificationService.shared.receiveStart(request) }
        }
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
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged).receive(on: DispatchQueue.main)) { _ in
            guard scenePhase == .active, authViewModel.isSignedIn else { return }
            onForegroundActive()
        }
    }

    /// アプリがフォアグラウンドで有効な状態になるたびに行う横断的な再計算処理。
    /// `onAppear`（コールドスタート）、`onChange(of: scenePhase)`（復帰）、日付変更から呼ばれる。
    /// 予定と記録に依存する処理は、読込みを待って決まった順に動かす（`ForegroundRefresh`。詳細設計13-4）
    private func onForegroundActive() {
        ForegroundRefresh.shared.request()

        // FR-25：日付・タイムゾーン・監視差分を照合し、現在時刻のロック状態を補正する。
        // 予定と記録に依存しないため、読込みを待たない
        Task {
            await ScheduledLockService.shared.reconcileOnForeground()
        }
    }
}

#Preview {
    RootView()
}
