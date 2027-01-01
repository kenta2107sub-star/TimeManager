import SwiftUI
import UserNotifications

/// SCR-11 設定（基本設計12-1）。一番上に、通知とアプリ休みが動いているかを出す。次にホームの絵を選ぶ欄。ほかは6つの絵から入る
struct SettingsView: View {
    @EnvironmentObject private var authViewModel: AuthViewModel
    @ObservedObject private var service: FirestoreService
    private let openAppLock: () -> Void
    @State private var savedScheduleApply: SavedScheduleApplyViewModel?
    @State private var sheet: Sheet?
    @State private var isShowingCategories = false
    @State private var isShowingBarcodes = false
    /// サインアウトを選んだ。土台の画面ごと入れ替わるので、下から出た画面が閉じ終わってから行う
    @State private var isSigningOut = false
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private enum Sheet: String, Identifiable {
        case defaults, delay, account
        var id: String { rawValue }
    }

    init(service: FirestoreService = .shared, openAppLock: @escaping () -> Void = {}) {
        self.service = service
        self.openAppLock = openAppLock
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 10) {
                if !service.isMemoryOnly { SettingsStatusRow(openAppLock: openAppLock) }
                HomePicturePicker()
                entrances
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
        }
        .background(Color.appPaper.ignoresSafeArea())
        .navigationTitle("設定")
        .navigationDestination(isPresented: $isShowingCategories) { CategoryManagementView() }
        .navigationDestination(isPresented: $isShowingBarcodes) { BarcodeItemsView(service: service) }
        .sheet(item: $savedScheduleApply) { model in
            ApplySavedScheduleSheet(service: service, model: model, onSuccess: OperationBanner.success)
        }
        .sheet(item: $sheet, onDismiss: signOutIfChosen) { sheet in
            switch sheet {
            case .defaults: PromiseDefaultsSheet()
            case .delay: DelayCalculationSheet()
            case .account: AccountSheet { isSigningOut = true }
            }
        }
    }

    private func signOutIfChosen() {
        guard isSigningOut else { return }
        isSigningOut = false
        authViewModel.signOut()
    }

    private var entrances: some View {
        // 文字を大きくしたときは2列にし、短い言葉が途中で折れないようにする
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: dynamicTypeSize.isAccessibilitySize ? 2 : 3), spacing: 10) {
            if !service.isMemoryOnly {
                BigTile(systemName: "tag", title: "絵と色") { isShowingCategories = true }
                BigTile(systemName: "barcode.viewfinder", title: "バーコード") { isShowingBarcodes = true }
            }
            BigTile(systemName: "calendar", title: "いつもの日") {
                guard let ownerID = service.privateEventOwnerID else { return }
                savedScheduleApply = SavedScheduleApplyViewModel(service: service, ownerID: ownerID)
            }
            .disabled(service.privateEventOwnerID == nil)
            if !service.isMemoryOnly {
                BigTile(systemName: "clock", title: "初期値") { sheet = .defaults }
                BigTile(systemName: "clock.badge.exclamationmark", title: "遅れの計算") { sheet = .delay }
                BigTile(systemName: "person", title: "アカウント") { sheet = .account }
            }
        }
    }
}

/// 通知とアプリ休みが、いま動いているか。止まっていたら赤くし、押すと直す所を開く
private struct SettingsStatusRow: View {
    let openAppLock: () -> Void
    @StateObject private var locks = AppLockViewModel()
    @State private var notification: UNAuthorizationStatus?

    var body: some View {
        HStack(spacing: 10) {
            notificationTile
            lockTile
        }
        .fixedSize(horizontal: false, vertical: true)
        .task { await readNotification() }
        // iPhoneの設定で変えて戻ったとき
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in Task { await readNotification() } }
    }

    private func readNotification() async { notification = await NotificationService.shared.authorizationStatus }

    private var notificationTile: some View {
        let isStopped = notification == .denied
        return BigTile(systemName: "bell", title: isStopped ? "通知は停止中" : "通知",
                       mark: isStopped ? .warning : notification.map(NotificationService.isAuthorized) == true ? .on : nil) {
            switch notification {
            case .denied:
                if let url = URL(string: UIApplication.openNotificationSettingsURLString) { UIApplication.shared.open(url) }
            case .notDetermined:
                Task {
                    await NotificationService.shared.requestAuthorizationIfNeeded()
                    NotificationService.shared.refreshSchedules()
                    await readNotification()
                }
            default:
                OperationBanner.success("通知は動いています")
            }
        }
        .accessibilityValue(isStopped ? "押すと、iPhoneの設定を開きます" : notification == .notDetermined ? "まだ許可していません" : "動いています")
    }

    private var lockTile: some View {
        let isBroken = AppLockViewModel.status(locks.nowLocks(at: Date())).status == .stopped
        let mark: BigTile.Mark? = locks.isDenied || isBroken ? .warning : locks.isAuthorized ? .on : nil
        return BigTile(systemName: AppSymbol.rest, title: mark == .warning ? "アプリ休みは停止中" : "アプリ休み", mark: mark) {
            if locks.isDenied {
                CameraSettings.open()
            } else if mark == .on {
                OperationBanner.success("アプリ休みは動いています")
            } else {
                openAppLock()
            }
        }
        .accessibilityValue(mark == .on ? "動いています" : locks.isDenied ? "押すと、iPhoneの設定を開きます" : isBroken ? "押すと、理由を見られます" : "まだ許可していません")
    }
}

#Preview {
    NavigationStack {
        SettingsView()
    }
    .environmentObject(AuthViewModel())
}
