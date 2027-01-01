import SwiftUI
import UIKit

enum AppTab: Hashable {
    case home
    case calendar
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

/// 下のタブ（ホーム・カレンダー・アプリ休み・設定）。振り返りのタブと、できなかった理由を聞く画面は
/// 2027-01-01に外した（基本設計14-5。「この1週間」は設定にある）
struct MainTabView: View {
    @EnvironmentObject private var authViewModel: AuthViewModel
    @StateObject private var tabRouter = TabRouter()
    @StateObject private var homeViewModel = HomeViewModel()
    /// バーコードの読み取り（FR-30）が手前にあるか。その間は、ホームの絵を止める
    @State private var isScanning = false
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
        .onReceive(NotificationService.shared.$pendingTapIdentifier.receive(on: DispatchQueue.main)) { identifier in
            guard identifier != nil, NotificationService.shared.consumePendingTap() else { return }
            tabRouter.navigateHomeFromNotification()
            homeViewModel.showToday()
        }
        // 読む物を決めた約束の「開始」。予定がまだ読めていなければ、読めた後にもう一度確かめる（FR-30）
        .onReceive(NotificationService.shared.$pendingStart.receive(on: DispatchQueue.main)) { _ in openStartRequest() }
        .onAppear {
            homeViewModel.presentScan = { [isScanning = $isScanning, service = homeViewModel.firestoreService] occurrence, code, onStart in
                isScanning.wrappedValue = true
                StartScanPresenter.present(occurrence, code: BarcodeStore.shared.named(code, ownerID: service.privateEventOwnerID ?? ""),
                                           onStart: onStart, onClose: { isScanning.wrappedValue = false })
            }
            // サインイン・初回案内の直後はRootViewの起動・復帰の処理が動かないため、ここでも要求する。
            // 起動時の要求と重なった分は1回にまとめられる
            ForegroundRefresh.shared.request()
        }
        // 予定と記録がそろった後に、待っていた「開始」を開く
        .onReceive(NotificationCenter.default.publisher(for: .timeManagerDataRefreshed)) { _ in openStartRequest() }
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
                HomeView(viewModel: homeViewModel, resetRequest: homeReset, isCovered: isScanning)
                    .safeAreaInset(edge: .bottom, spacing: 0) { runningRecordDock }
            })),
         NativeTabContent(id: .calendar, title: "カレンダー", systemImage: "calendar", selectedSystemImage: "calendar.circle.fill", content: hosted(
            NavigationStack {
                CalendarView(resetRequest: calendarReset)
                    .safeAreaInset(edge: .bottom, spacing: 0) { runningRecordDock }
            })),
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
