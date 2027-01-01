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
    // refreshPendingTargets()で実データへ更新する（下記onReceive参照）
    @StateObject private var excuseViewModel = ExcuseViewModel(targets: [])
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
        .sheet(isPresented: .constant(excuseViewModel.isPresented)) {
            NavigationStack {
                ExcuseRecordView(viewModel: excuseViewModel)
            }
            .interactiveDismissDisabled()
        }
        .onReceive(NotificationService.shared.$pendingTapIdentifier.receive(on: DispatchQueue.main)) { identifier in
            guard identifier != nil, NotificationService.shared.consumePendingTap() else { return }
            tabRouter.navigateHomeFromNotification()
            homeViewModel.showToday()
        }
        // 読む物を決めた約束の「開始」。予定がまだ読めていなければ、読めた後にもう一度確かめる（FR-30）
        .onReceive(NotificationService.shared.$pendingStart.receive(on: DispatchQueue.main)) { _ in openStartRequest() }
        .onAppear {
            homeViewModel.presentScan = { [weak excuseViewModel, service = homeViewModel.firestoreService] occurrence, code, onStart in
                excuseViewModel?.isCovered = true
                StartScanPresenter.present(occurrence, code: BarcodeStore.shared.named(code, ownerID: service.privateEventOwnerID ?? ""),
                                           onStart: onStart, onClose: { excuseViewModel?.isCovered = false })
            }
            // サインイン・初回案内の直後はRootViewの起動・復帰の処理が動かないため、ここでも要求する。
            // 起動時の要求と重なった分は1回にまとめられる
            ForegroundRefresh.shared.request()
        }
        // FR-15 Step1：予定と記録がそろい、ウィジェットの記録を反映した後に対象を選ぶ
        .onReceive(NotificationCenter.default.publisher(for: .timeManagerDataRefreshed)) { _ in
            // 読み取りを先に出し、理由は閉じた後に聞く
            openStartRequest()
            excuseViewModel.refreshPendingTargets()
        }
    }

    private func openStartRequest() {
        let inbox = NotificationService.shared
        guard let request = inbox.currentStartRequest(), homeViewModel.firestoreService.dataReadiness >= .local else { return }
        inbox.clearStartRequest()
        tabRouter.navigateHomeFromNotification()
        homeViewModel.showToday()
        if let occurrence = homeViewModel.occurrence(for: request) { homeViewModel.startRecord(for: occurrence) }
    }

    private var nativeTabs: [NativeTabContent] {
        [NativeTabContent(id: .home, title: "ホーム", systemImage: "house", selectedSystemImage: "house.fill", content: hosted(
            NavigationStack(path: $tabRouter.homePath) {
                HomeView(viewModel: homeViewModel, resetRequest: homeReset, isCovered: excuseViewModel.isPresented || excuseViewModel.isCovered)
                    .safeAreaInset(edge: .bottom, spacing: 0) { runningRecordDock }
            })),
         NativeTabContent(id: .calendar, title: "カレンダー", systemImage: "calendar", selectedSystemImage: "calendar.circle.fill", content: hosted(
            NavigationStack {
                CalendarView(resetRequest: calendarReset)
                    .safeAreaInset(edge: .bottom, spacing: 0) { runningRecordDock }
            })),
         NativeTabContent(id: .garden, title: "振り返り", systemImage: "leaf", selectedSystemImage: "leaf.fill", content: hosted(NavigationStack { GardenView() })),
         NativeTabContent(id: .appLock, title: "アプリ休み", systemImage: AppSymbol.rest, selectedSystemImage: AppSymbol.rest, content: hosted(NavigationStack { AppLockView() })),
         NativeTabContent(id: .settings, title: "設定", systemImage: "gearshape", selectedSystemImage: "gearshape.fill", content: hosted(NavigationStack {
             SettingsView(openAppLock: { [tabRouter] in tabRouter.selectedTab = .appLock })
         }))]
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
                        allowsRecording: !homeViewModel.firestoreService.isMemoryOnly,
                        colorHex: { homeViewModel.category(for: $0.schedule)?.colorHex ?? "#CED4DA" },
                        lock: { PromiseLockService.shared.notice(for: $0.schedule.id, on: $0.startDateKey, at: context.date,
                                                                 isDenied: ScreenTimeService.shared.authorizationStatus == .denied) })
                }
                .appShadow(.raised)
                .padding(.horizontal, 12).padding(.vertical, 8)
                // 後ろの予定が、パネルの左右と下のすき間から見えないようにする
                .background(Color.appPaper)
            }
        }
    }
}

#Preview {
    MainTabView()
        .environmentObject(AuthViewModel())
}
