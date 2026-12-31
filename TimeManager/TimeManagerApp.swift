import SwiftUI
import FirebaseCore

@main
struct TimeManagerApp: App {
    init() {
        Self.applyTypefaceToUIKit()
        #if DEBUG
        if !Self.isTestHost && !ProcessInfo.processInfo.arguments.contains("--private-calendar-demo") && !Self.showsSavedScheduleDemo {
            FirebaseApp.configure()
            _ = NotificationService.shared
        }
        #else
        FirebaseApp.configure()
        _ = NotificationService.shared
        #endif
    }

    /// 画面の上の題とボタン、下のタブ、切り替えの選択欄はUIKitが描くので、ここで書体を渡す（詳細設計15-7）
    private static func applyTypefaceToUIKit() {
        func font(_ size: CGFloat, _ weight: Font.Weight) -> UIFont? { AppTypeface.name(for: weight).flatMap { UIFont(name: $0, size: size) } }
        // 場所の大きさが決まっているので、文字を大きくする設定では広げない。大きい題だけは、上限を付けて広げる
        if let title = font(17, .semibold) { UINavigationBar.appearance().titleTextAttributes = [.font: title] }
        if let title = font(34, .semibold) {
            let scaled = UIFontMetrics(forTextStyle: .largeTitle).scaledFont(for: title, maximumPointSize: 44)
            UINavigationBar.appearance().largeTitleTextAttributes = [.font: scaled]
        }
        if let button = font(17, .regular) {
            for state in [UIControl.State.normal, .highlighted, .disabled] { UIBarButtonItem.appearance().setTitleTextAttributes([.font: button], for: state) }
        }
        for state in [UIControl.State.normal, .selected] {
            if let tab = font(10, .medium) { UITabBarItem.appearance().setTitleTextAttributes([.font: tab], for: state) }
            if let segment = font(13, .medium) { UISegmentedControl.appearance().setTitleTextAttributes([.font: segment], for: state) }
        }
    }

    private static var isTestHost: Bool {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil || NSClassFromString("XCTestCase") != nil
    }

    #if DEBUG
    private static var showsSavedScheduleDemo: Bool {
        ProcessInfo.processInfo.arguments.contains("--saved-schedule-demo")
    }
    #endif

    var body: some Scene {
        WindowGroup {
            Group {
                if Self.isTestHost {
                    Color.clear
                } else {
                    #if DEBUG
                    if Self.showsSavedScheduleDemo {
                        PrivateCalendarDemoRoot(showsSavedSchedules: true)
                            .modifier(OperationBannerHost())
                    } else if ProcessInfo.processInfo.arguments.contains("--private-calendar-demo") {
                        PrivateCalendarDemoRoot()
                            .modifier(OperationBannerHost())
                    } else {
                        RootView()
                    }
                    #else
                    RootView()
                    #endif
                }
            }
                // アプリ全体が日本語UI前提のため、端末の言語設定に関わらず`DatePicker`等の
                // システム標準コンポーネントも日本語（カレンダーの曜日・月名等）で表示する
                // （2026-07-24追加。単発予定の日付ピッカーが英語表示になっていた不具合の修正）
                .environment(\.locale, Locale(identifier: "ja_JP"))
                .appTextDefaults()
        }
    }
}
