import SwiftUI
import FirebaseCore

@main
struct TimeManagerApp: App {
    init() {
        #if DEBUG
        if !ProcessInfo.processInfo.arguments.contains("--private-calendar-demo") { FirebaseApp.configure() }
        #else
        FirebaseApp.configure()
        #endif
    }

    var body: some Scene {
        WindowGroup {
            Group {
                if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
                    || NSClassFromString("XCTestCase") != nil {
                    Color.clear
                } else {
                    #if DEBUG
                    if ProcessInfo.processInfo.arguments.contains("--private-calendar-demo") {
                        PrivateCalendarDemoRoot()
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
