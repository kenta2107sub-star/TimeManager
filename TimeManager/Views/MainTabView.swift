import SwiftUI

enum AppTab: Hashable {
    case home
    case calendar
    case garden
    case review
    case settings
}

/// 画面遷移図の「保存 / 削除 → SCR-03」のようにタブをまたいだ遷移を行うための共有状態。
final class TabRouter: ObservableObject {
    @Published var selectedTab: AppTab = .home
    @Published var homePath = NavigationPath()

    /// FR-06〜08：通知タップ時にホームタブへ切り替え、スケジュール詳細画面を開く
    func navigateToScheduleFromNotification(_ occurrence: ScheduleOccurrence) {
        selectedTab = .home
        homePath = NavigationPath()
        homePath.append(occurrence)
    }
}

/// SCR-03のタブバー（ホーム／カレンダー／庭／振り返り／設定）に対応する。
/// 「庭」（SCR-10。2026-07-23追加）はカレンダーと振り返りの間に配置する。
struct MainTabView: View {
    @StateObject private var tabRouter = TabRouter()
    // FR-15は未実装のため、実装されるまでモックのダミー対象（MockData.unrecordedExcuseTargets）を使わず空で開始する
    @StateObject private var excuseViewModel = ExcuseViewModel(targets: [])

    var body: some View {
        TabView(selection: $tabRouter.selectedTab) {
            NavigationStack(path: $tabRouter.homePath) {
                HomeView()
            }
            .tabItem { Label("ホーム", systemImage: tabRouter.selectedTab == .home ? "house.fill" : "house") }
            .tag(AppTab.home)

            NavigationStack {
                CalendarView()
            }
            .tabItem { Label("カレンダー", systemImage: tabRouter.selectedTab == .calendar ? "calendar.circle.fill" : "calendar") }
            .tag(AppTab.calendar)

            NavigationStack {
                GardenView()
            }
            .tabItem { Label("庭", systemImage: tabRouter.selectedTab == .garden ? "leaf.fill" : "leaf") }
            .tag(AppTab.garden)

            NavigationStack {
                ReviewView()
            }
            .tabItem { Label("振り返り", systemImage: tabRouter.selectedTab == .review ? "chart.bar.fill" : "chart.bar") }
            .tag(AppTab.review)

            NavigationStack {
                SettingsView()
            }
            .tabItem { Label("設定", systemImage: tabRouter.selectedTab == .settings ? "gearshape.fill" : "gearshape") }
            .tag(AppTab.settings)
        }
        .tint(Color.appLeafText)
        .environmentObject(tabRouter)
        .sheet(isPresented: .constant(!excuseViewModel.pendingTargets.isEmpty)) {
            NavigationStack {
                ExcuseRecordView(viewModel: excuseViewModel)
            }
            .interactiveDismissDisabled()
        }
        .onReceive(NotificationService.shared.$pendingTapIdentifier) { identifier in
            guard let identifier else { return }
            NotificationService.shared.pendingTapIdentifier = nil
            guard let scheduleId = NotificationService.scheduleId(fromIdentifier: identifier),
                  let schedule = FirestoreService.shared.schedules.first(where: { $0.id == scheduleId }) else { return }
            let occurrenceDate = NotificationService.date(fromIdentifier: identifier) ?? Date()
            tabRouter.navigateToScheduleFromNotification(ScheduleOccurrence(schedule: schedule, date: occurrenceDate))
        }
    }
}

#Preview {
    MainTabView()
        .environmentObject(AuthViewModel())
}
