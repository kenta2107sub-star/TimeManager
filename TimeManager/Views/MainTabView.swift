import SwiftUI
import UIKit

enum AppTab: Hashable {
    case home
    case calendar
    /// GardenView（SCR-10）。タブラベルは2026-07-29より「振り返り」（ケース名は画面実体のまま維持）
    case garden
    /// AppLockView（SCR-12。2026-07-29新設。旧`review`ケース＝ReviewViewの位置を置換）
    case appLock
    case settings
}

/// 画面遷移図の「保存 / 削除 → SCR-03」のようにタブをまたいだ遷移を行うための共有状態。
final class TabRouter: ObservableObject {
    @Published var selectedTab: AppTab = .home {
        didSet { if !isNativeUserSelection { programmaticSelectionRevision &+= 1 } }
    }
    private(set) var programmaticSelectionRevision = 0
    private var isNativeUserSelection = false

    func selectFromNativeUser(_ tab: AppTab) {
        isNativeUserSelection = true
        selectedTab = tab
        isNativeUserSelection = false
    }
    @Published var homePath = NavigationPath()

    /// FR-06〜08：通知タップ時にホームタブへ切り替える。2026-08-12改訂：以前はスケジュール編集画面
    /// （`ScheduleEditDestination`）まで自動的にプッシュ遷移していたが、ユーザー要望によりホーム画面
    /// （一覧）を表示するだけに変更した（`homePath`を空にすることで、既存のプッシュ状態が残っていても
    /// ホーム画面のトップまで戻す）
    func navigateHomeFromNotification() {
        selectedTab = .home
        homePath = NavigationPath()
    }
}

/// SCR-03のタブバー（ホーム／カレンダー／振り返り／アプリロック／設定）に対応する。
/// 2026-07-29改訂：「庭」タブのラベルを「振り返り」に変更し（画面はSCR-10のまま。下部に旧SCR-06の
/// 内容を統合）、旧「振り返り」タブの位置に新設の「アプリロック」（SCR-12）を配置した。
struct MainTabView: View {
    @EnvironmentObject private var authViewModel: AuthViewModel
    @StateObject private var tabRouter = TabRouter()
    @StateObject private var homeViewModel = HomeViewModel()
    // 2026-07-30：FR-15をFirestoreの実データに接続。空で開始し、フォアグラウンド復帰のたびに
    // refreshPendingTargets()で実データへ更新する（下記onAppear/onChange参照）
    @StateObject private var excuseViewModel = ExcuseViewModel(targets: [])
    @Environment(\.scenePhase) private var scenePhase
    @State private var homeReset = 0
    @State private var calendarReset = 0

    var body: some View {
        NativeTabContainer(router: tabRouter, tabs: nativeTabs, tint: UIColor(Color.appLeafText)) { tab in
            if tab == .home { homeReset &+= 1 }
            if tab == .calendar { calendarReset &+= 1 }
        }
        .ignoresSafeArea(.container, edges: .bottom)
        .background { Color.appPaper.ignoresSafeArea(.container) }
        .tint(Color.appLeafText)
        .environmentObject(tabRouter)
        .sheet(isPresented: .constant(!excuseViewModel.pendingTargets.isEmpty)) {
            NavigationStack {
                ExcuseRecordView(viewModel: excuseViewModel)
            }
            .interactiveDismissDisabled()
        }
        .onReceive(NotificationService.shared.$pendingTapIdentifier.receive(on: DispatchQueue.main)) { identifier in
            guard identifier != nil, NotificationService.shared.consumePendingTap() else { return }
            tabRouter.navigateHomeFromNotification()
        }
        .onAppear {
            // FR-15 Step1（2026-07-30追加）：RootView.onForegroundActiveと同じ理由で、
            // scenePhaseのonChangeはコールドスタート時に発火しないためonAppearでも呼ぶ
            excuseViewModel.refreshPendingTargets()
        }
        .onChange(of: scenePhase) { newPhase in
            guard newPhase == .active else { return }
            excuseViewModel.refreshPendingTargets()
        }
    }

    private var nativeTabs: [NativeTabContent] {
        [NativeTabContent(id: .home, title: "ホーム", systemImage: "house", selectedSystemImage: "house.fill", content: hosted(
            NavigationStack(path: $tabRouter.homePath) {
                HomeView(viewModel: homeViewModel, resetRequest: homeReset)
                    .safeAreaInset(edge: .bottom, spacing: 0) { runningRecordDock }
            })),
         NativeTabContent(id: .calendar, title: "カレンダー", systemImage: "calendar", selectedSystemImage: "calendar.circle.fill", content: hosted(
            NavigationStack {
                CalendarView(resetRequest: calendarReset)
                    .safeAreaInset(edge: .bottom, spacing: 0) { runningRecordDock }
            })),
         NativeTabContent(id: .garden, title: "振り返り", systemImage: "leaf", selectedSystemImage: "leaf.fill", content: hosted(NavigationStack { GardenView() })),
         NativeTabContent(id: .appLock, title: "アプリロック", systemImage: "lock", selectedSystemImage: "lock.fill", content: hosted(NavigationStack { AppLockView() })),
         NativeTabContent(id: .settings, title: "設定", systemImage: "gearshape", selectedSystemImage: "gearshape.fill", content: hosted(NavigationStack { SettingsView() }))]
    }

    private func hosted<Content: View>(_ content: Content) -> AnyView {
        AnyView(content.environmentObject(authViewModel).environmentObject(tabRouter))
    }

    private var runningRecordDock: some View {
        Group {
            if !homeViewModel.runningOccurrences.isEmpty {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    RunningRecordDockView(occurrences: homeViewModel.runningOccurrences,
                        records: homeViewModel.firestoreService.records, now: context.date,
                        selectedID: homeViewModel.selectedRunningID, onSelect: homeViewModel.selectRunningRecord,
                        onStop: homeViewModel.stopRecord, onCancel: homeViewModel.cancelRecord,
                        allowsRecording: !homeViewModel.firestoreService.isMemoryOnly)
                }
                .padding(.horizontal, 16).padding(.bottom, 8)
            }
        }
    }
}

#Preview {
    MainTabView()
        .environmentObject(AuthViewModel())
}
