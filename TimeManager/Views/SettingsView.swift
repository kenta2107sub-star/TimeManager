import SwiftUI
import UserNotifications

/// SCR-11 設定（基本設計14-5）。一番上に、通知とアプリ休みが動いているかを出す。下は、説明を付けた行の一覧
struct SettingsView: View {
    @EnvironmentObject private var authViewModel: AuthViewModel
    @ObservedObject private var service: FirestoreService
    private let openAppLock: () -> Void
    /// 開いている画面。戻る動きの間も中身を残すため、閉じても`nil`にしない
    @State private var page = Page.savedDays
    @State private var isShowingPage = false
    @State private var sheet: Sheet?
    /// 行に出す、いまの値。端末の設定は変わっても画面に伝わらないので、開いたときと選び直した後に読み直す
    @State private var defaultsText = ""
    @State private var delayText = ""
    /// サインアウトを選んだ。土台の画面ごと入れ替わるので、下から出た画面が閉じ終わってから行う
    @State private var isSigningOut = false

    private enum Page { case savedDays, repeating, categories, barcodes }

    private enum Sheet: String, Identifiable {
        case week, defaults, delay, account
        var id: String { rawValue }
    }

    init(service: FirestoreService = .shared, openAppLock: @escaping () -> Void = {}) {
        self.service = service
        self.openAppLock = openAppLock
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                if !service.isMemoryOnly {
                    heading("いまの状態")
                    SettingsStatusCard(openAppLock: openAppLock)
                }
                rows
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
        }
        .background(Color.appPaper.ignoresSafeArea())
        .navigationTitle("設定")
        .navigationDestination(isPresented: $isShowingPage) { destination }
        .onAppear(perform: readValues)
        .onReceive(NotificationCenter.default.publisher(for: .timeManagerDataRefreshed)) { _ in readValues() }
        .sheet(item: $sheet, onDismiss: {
            readValues()
            signOutIfChosen()
        }) { sheet in
            switch sheet {
            case .week: WeekReviewSheet(service: service)
            case .defaults: PromiseDefaultsSheet()
            case .delay: DelayCalculationSheet()
            case .account: AccountSheet { isSigningOut = true }
            }
        }
    }

    @ViewBuilder
    private var destination: some View {
        switch page {
        case .savedDays:
            if let ownerID = service.privateEventOwnerID { SavedDaysView(service: service, ownerID: ownerID) }
        case .repeating: RepeatingEventsView(service: service)
        case .categories: CategoryManagementView()
        case .barcodes: BarcodeItemsView(service: service)
        }
    }

    private func open(_ page: Page) {
        self.page = page
        isShowingPage = true
    }

    private func readValues() {
        let values = PromiseDefaults.load()
        defaultsText = "長さ\(ClockText.length(values.lengthMinutes))・\(values.nag.everyMinutes)分おきに\(values.nag.times)回"
        // 変えた値は明日から効くので、今日の数え方と分けて書く
        func name(_ mode: DelayCalculationMode) -> String { mode == .startAndEnd ? "開始と終了の遅れを足す" : "終了の遅れだけを数える" }
        delayText = name(.current) + (DelayCalculationMode.draft == .current ? "" : "（明日から、\(name(.draft))）")
    }

    private func signOutIfChosen() {
        guard isSigningOut else { return }
        isSigningOut = false
        authViewModel.signOut()
    }

    @ViewBuilder
    private var rows: some View {
        heading("予定")
        SettingRows {
            SettingRow(systemName: "text.alignleft", title: "いつもの日", detail: "よくある1日を作って、まとめて入れる") { open(.savedDays) }
                .disabled(service.privateEventOwnerID == nil)
            Divider()
            SettingRow(systemName: "repeat", title: "くり返しの予定", detail: "ゴミ出しなど、プライベートのくり返し") { open(.repeating) }
            if !service.isMemoryOnly {
                Divider()
                SettingRow(systemName: "tag", title: "カテゴリ", detail: "絵と色を付ける") { open(.categories) }
                Divider()
                SettingRow(systemName: "clock", title: "新しい予定の初めの値", detail: defaultsText) { sheet = .defaults }
            }
        }
        heading("約束")
        SettingRows {
            SettingRow(systemName: "leaf", title: "この1週間", detail: "できた日と、直したほうがいい約束") { sheet = .week }
            if !service.isMemoryOnly {
                Divider()
                SettingRow(systemName: "barcode.viewfinder", title: "バーコード", detail: "約束を始めるときに読む物") { open(.barcodes) }
                Divider()
                SettingRow(systemName: "clock.badge.exclamationmark", title: "遅れの数え方", detail: delayText) { sheet = .delay }
            }
        }
        HomePicturePicker().padding(.top, 6)
        if !service.isMemoryOnly {
            SettingRows {
                SettingRow(systemName: "person", title: "アカウント", detail: "サインアウト・アプリの版") { sheet = .account }
            }
            .padding(.top, 6)
        }
    }

    private func heading(_ text: String) -> some View {
        Text(text).font(.appFont(.subheadline)).foregroundStyle(Color.appInk).padding(.leading, 4).padding(.top, 8).accessibilityAddTraits(.isHeader)
    }
}

/// 設定の行をまとめる白い枠
private struct SettingRows<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(spacing: 0, content: content).padding(.horizontal, 14).padding(.vertical, 4)
            .frame(maxWidth: .infinity).softCard(cornerRadius: DesignTokens.cornerRadiusMedium)
    }
}

/// 絵・名前・説明の1行。押すと、その設定を開く
private struct SettingRow: View {
    let systemName: String
    let title: String
    let detail: String
    let action: () -> Void

    var body: some View {
        Button {
            Haptics.impact(.light)
            action()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: systemName).font(.system(size: 18)).foregroundStyle(Color.appLeafText).frame(width: 28).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.appFont(.body)).foregroundStyle(Color.appInk)
                    Text(detail).font(.appFont(.footnote, weight: .regular)).foregroundStyle(Color.appInkMuted)
                }
                .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.system(size: 14, weight: .semibold)).foregroundStyle(Color.appInkMuted).accessibilityHidden(true)
            }
            .frame(minHeight: 58)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
    }
}

/// 通知とアプリ休みが、いま動いているか。止まっていたら赤くし、押すと直す所を開く
private struct SettingsStatusCard: View {
    let openAppLock: () -> Void
    @StateObject private var locks = AppLockViewModel()
    @State private var notification: UNAuthorizationStatus?

    var body: some View {
        SettingRows {
            notificationRow
            Divider()
            lockRow
        }
        .task { await readNotification() }
        // iPhoneの設定で変えて戻ったとき
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in Task { await readNotification() } }
    }

    private func readNotification() async { notification = await NotificationService.shared.authorizationStatus }

    @ViewBuilder
    private var notificationRow: some View {
        switch notification {
        case .denied:
            row("bell", "通知", "停止中", isStopped: true, hint: "iPhoneの設定を開きます") {
                if let url = URL(string: UIApplication.openNotificationSettingsURLString) { UIApplication.shared.open(url) }
            }
        case .notDetermined:
            row("bell", "通知", "まだ許可していません", hint: "許可を聞く画面を出します") {
                Task {
                    await NotificationService.shared.requestAuthorizationIfNeeded()
                    NotificationService.shared.refreshSchedules()
                    await readNotification()
                }
            }
        default:
            row("bell", "通知", notification.map(NotificationService.isAuthorized) == true ? "動いています" : "")
        }
    }

    @ViewBuilder
    private var lockRow: some View {
        let isBroken = AppLockViewModel.status(locks.nowLocks(at: Date())).status == .stopped
        if locks.isDenied {
            row(AppSymbol.rest, "アプリ休み", "停止中", isStopped: true, hint: "iPhoneの設定を開きます") { CameraSettings.open() }
        } else if isBroken {
            row(AppSymbol.rest, "アプリ休み", "停止中", isStopped: true, hint: "理由を見られます", action: openAppLock)
        } else if locks.isAuthorized {
            row(AppSymbol.rest, "アプリ休み", "動いています")
        } else {
            row(AppSymbol.rest, "アプリ休み", "まだ許可していません", hint: "アプリ休みの画面を開きます", action: openAppLock)
        }
    }

    /// 動いていて、押しても何も起きない行は、ボタンにしない
    @ViewBuilder
    private func row(_ symbol: String, _ title: String, _ state: String, isStopped: Bool = false, hint: String = "", action: (() -> Void)? = nil) -> some View {
        let content = HStack(spacing: 12) {
            Image(systemName: symbol).font(.system(size: 18)).foregroundStyle(isStopped ? Color.appDuskText : .appLeafText).frame(width: 28).accessibilityHidden(true)
            Text(title).font(.appFont(.body)).foregroundStyle(Color.appInk)
            Spacer(minLength: 8)
            if !state.isEmpty {
                HStack(spacing: 4) {
                    if action == nil { Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).accessibilityHidden(true) }
                    Text(state).font(.appFont(.footnote))
                    if action != nil { Image(systemName: "chevron.right").font(.system(size: 11, weight: .bold)).accessibilityHidden(true) }
                }
                .foregroundStyle(isStopped ? Color.appDuskText : .appLeafText)
                .padding(.horizontal, 10).padding(.vertical, 5)
                .background(isStopped ? Color.appDusk.opacity(0.15) : .appLeafFaint, in: Capsule())
            }
        }
        .frame(minHeight: 52)
        .contentShape(Rectangle())
        if let action {
            Button(action: action) { content }.buttonStyle(.plain).accessibilityElement(children: .combine).accessibilityHint(hint)
        } else {
            content.accessibilityElement(children: .combine)
        }
    }
}

#Preview {
    NavigationStack {
        SettingsView()
    }
    .environmentObject(AuthViewModel())
}
