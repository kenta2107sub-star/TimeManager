import SwiftUI
import FirebaseCore

@main
struct TimeManagerApp: App {
    init() {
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
        }
    }
}
