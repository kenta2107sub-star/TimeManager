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
        }
        .onChange(of: scenePhase) { newPhase in
            guard newPhase == .active, authViewModel.isSignedIn else { return }
            // FR-19共通ルール#7 トリガー③：フォアグラウンド復帰のたびに7日先までの通知範囲を延長する
            Task {
                for schedule in FirestoreService.shared.schedules {
                    await NotificationService.shared.rescheduleNotifications(for: schedule)
                }
            }
            // FR-20：日付が変わっている可能性があるため、フォアグラウンド復帰のたびに
            // ウィジェットの当日データを再計算する
            WidgetDataBridge.updateTodaySchedules(FirestoreService.shared.schedules(on: Date()))
        }
    }
}

#Preview {
    RootView()
}
